import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/api_service.dart';
import '../services/secure_storage_service.dart';
import '../services/settings_service.dart';
import 'beranda.dart';

class LoginPage extends StatefulWidget {
  final Future<List<KasirModel>> Function()? fetchCashiers;
  final Future<Map<String, dynamic>> Function(
    String cashier,
    String? cashierId,
    String passkey,
  )? onVerifyPasskey;
  final Future<void> Function(String kasir, String shift)? onSaveSession;

  const LoginPage({
    super.key,
    this.fetchCashiers,
    this.onVerifyPasskey,
    this.onSaveSession,
  });

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  // Palette warna tema PrekDuaDara (selaras dengan desain web)
  static const Color bgDark = Color(0xFF0D0E0D);
  static const Color darkGreen = Color(0xFF153B2B);
  static const Color warmCream = Color(0xFFF7F5EE);
  static const Color warmTerracotta = Color(0xFFD96B27);
  static const Color cardCharcoal = Color(0xFF222421);
  static const Color subTextLight = Color(0xFFD6D3CD);
  static const Color textDark = Color(0xFF111111);
  static const Color subTextGrey = Color(0xFF6B7280);

  late String _currentKasir;
  late String _currentShift;
  late String _currentShiftTime;
  String? _currentKasirId;

  List<KasirModel> _cashiers = [];
  bool _isLoadingCashiers = true;
  bool _isStartingShift = false;

  @override
  void initState() {
    super.initState();
    _initShiftByCurrentTime();
    _loadCashiersFromBackend();
  }

  void _initShiftByCurrentTime() {
    final now = DateTime.now();
    final hour = now.hour;

    _currentKasirId = null;
    _currentKasir = 'Pilih Kasir';

    if (hour >= 8 && hour < 12) {
      _currentShift = 'Shift Pagi';
      _currentShiftTime = '08:00 – 12:00 WIB';
    } else if (hour >= 12 && hour < 17) {
      _currentShift = 'Shift Siang';
      _currentShiftTime = '12:00 – 17:00 WIB';
    } else {
      _currentShift = 'Shift Malam';
      _currentShiftTime = '17:00 – 22:00 WIB';
    }
  }

  /// Sinkronisasi daftar staf kasir aktif langsung dari backend MariaDB
  Future<void> _loadCashiersFromBackend({
    bool silent = false,
    VoidCallback? onUpdated,
  }) async {
    if (!silent && mounted) {
      setState(() {
        _isLoadingCashiers = true;
      });
      onUpdated?.call();
    }
    try {
      final list = await (widget.fetchCashiers?.call() ??
          ApiService.ambilDaftarKasir());
      if (!mounted) return;

      final activeCashiers = list.where((c) => c.isActive).toList();
      KasirModel? nextSelected;
      if (activeCashiers.isNotEmpty) {
        final existingIdx = activeCashiers.indexWhere(
          (c) =>
              (_currentKasirId != null && c.id == _currentKasirId) ||
              c.shortName.toLowerCase() == _currentKasir.toLowerCase(),
        );
        nextSelected = existingIdx >= 0
            ? activeCashiers[existingIdx]
            : _findBestKasirByHour(activeCashiers);
      }

      setState(() {
        _cashiers = activeCashiers;
        _isLoadingCashiers = false;
        if (nextSelected != null) {
          _currentKasirId = nextSelected.id;
          _currentKasir = nextSelected.shortName;
          _currentShift = nextSelected.shiftName;
          _currentShiftTime = nextSelected.shiftHours;
        } else {
          _currentKasirId = null;
          _currentKasir = 'Pilih Kasir';
        }
      });
      onUpdated?.call();
    } catch (e) {
      debugPrint('Error load cashiers in Login: $e');
      if (mounted) {
        setState(() {
          _isLoadingCashiers = false;
        });
        onUpdated?.call();
      }
    }
  }

  KasirModel _findBestKasirByHour(List<KasirModel> list) {
    final activeList = list.where((c) => c.isActive).toList();
    final pool = activeList.isNotEmpty ? activeList : list;
    final now = DateTime.now();

    // 1. Prioritas utama: Kasir yang jam kerjanya (reguler maupun jam kustom) mencakup waktu sekarang
    for (final c in pool) {
      if (c.isWorkingAt(now)) {
        return c;
      }
    }

    // 2. Fallback: Cocokkan berdasarkan pembagian shift umum
    final hour = now.hour;
    String target = 'pagi';
    if (hour >= 12 && hour < 17) target = 'siang';
    if (hour >= 17 || hour < 8) target = 'malam';

    return pool.firstWhere(
      (c) => c.shift.toLowerCase().contains(target),
      orElse: () => pool.first,
    );
  }

  void _selectKasir(KasirModel k) {
    setState(() {
      _currentKasirId = k.id;
      _currentKasir = k.shortName;
      _currentShift = k.shiftName;
      _currentShiftTime = k.shiftHours;
    });
  }

  Future<void> _handleMulaiShift() async {
    if (_isStartingShift) return;

    if (_currentKasir == 'Pilih Kasir') {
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
                  'Pilih kasir terlebih dahulu!',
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

    final verifyPasskey = widget.onVerifyPasskey ??
        (cashier, cashierId, passkey) => ApiService.loginKasir(
              cashier,
              cashierId: cashierId,
              passkey: passkey,
            );

    final verifyResult = await showDialog<Map<String, dynamic>?>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => _PasskeyDialog(
        cashierName: _currentKasir,
        cashierId: _currentKasirId,
        shiftName: _currentShift,
        onVerify: verifyPasskey,
      ),
    );

    if (verifyResult == null || verifyResult['success'] != true || !mounted) {
      return;
    }

    int? verifiedPasskeyVersion;
    final rawData = verifyResult['data'];
    if (rawData is Map) {
      final rawPv = rawData['passkeyVersion'] ?? rawData['passkey_version'];
      verifiedPasskeyVersion =
          rawPv is int ? rawPv : int.tryParse(rawPv?.toString() ?? '');
    }

    setState(() => _isStartingShift = true);

    try {
      // Simpan sesi kasir aktif ke SecureStorage & SharedPreferences setelah passkey terverifikasi
      if (widget.onSaveSession != null) {
        await widget.onSaveSession!(_currentKasir, _currentShift);
      } else {
        await SecureStorageService().saveSession(
          kasir: _currentKasir,
          shift: _currentShift,
          passkeyVersion: verifiedPasskeyVersion,
        );
        await SettingsService.setLastKasir(_currentKasir);
      }

      if (!mounted) return;

      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (context) => BerandaPage(
            currentKasir: _currentKasir,
            currentShift: _currentShift,
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isStartingShift = false);
      }
    }
  }

  String _getFormattedDate() {
    final now = DateTime.now();
    const days = [
      'Senin',
      'Selasa',
      'Rabu',
      'Kamis',
      'Jumat',
      'Sabtu',
      'Minggu'
    ];
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'Mei',
      'Jun',
      'Jul',
      'Agu',
      'Sep',
      'Okt',
      'Nov',
      'Des'
    ];
    final dayName = days[now.weekday - 1];
    final monthName = months[now.month - 1];
    return '$dayName, ${now.day} $monthName ${now.year}';
  }

  String _getFormattedTime() {
    final now = DateTime.now();
    final hour = now.hour.toString().padLeft(2, '0');
    final minute = now.minute.toString().padLeft(2, '0');
    return '$hour:$minute WIB';
  }

  void _showGantiKasirDialog() {
    bool didTriggerRefresh = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      backgroundColor: Colors.white,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (sheetCtx, setSheetState) {
            if (!didTriggerRefresh) {
              didTriggerRefresh = true;
              Future.microtask(() {
                _loadCashiersFromBackend(
                  silent: _cashiers.isNotEmpty,
                  onUpdated: () {
                    if (sheetCtx.mounted) {
                      setSheetState(() {});
                    }
                  },
                );
              });
            }

            final activeCashiers =
                _cashiers.where((c) => c.isActive).toList();

            return SafeArea(
              child: Padding(
                padding: EdgeInsets.only(
                  left: 20,
                  right: 20,
                  top: 20,
                  bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Pilih Kasir Bertugas',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w900,
                                  color: textDark,
                                ),
                              ),
                              SizedBox(height: 2),
                              Text(
                                'Hanya menampilkan kasir dengan akses aktif',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: subTextGrey,
                                ),
                              ),
                            ],
                          ),
                          IconButton(
                            icon: const Icon(
                              Icons.refresh_rounded,
                              color: darkGreen,
                            ),
                            tooltip: 'Muat ulang dari server',
                            onPressed: () {
                              _loadCashiersFromBackend(
                                onUpdated: () {
                                  if (sheetCtx.mounted) {
                                    setSheetState(() {});
                                  }
                                },
                              );
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      if (_isLoadingCashiers)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 24),
                          child: Center(
                            child: Column(
                              children: [
                                CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                  color: darkGreen,
                                ),
                                SizedBox(height: 12),
                                Text(
                                  'Memuat daftar kasir dari server...',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: subTextGrey,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      else if (activeCashiers.isEmpty)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF9FAFB),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: const Color(0xFFE5E7EB),
                            ),
                          ),
                          child: Column(
                            children: [
                              const Text(
                                'Belum ada kasir aktif yang tersedia. Pastikan koneksi aktif dan saklar Akses Aktif kasir sudah dinyalakan di web admin.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: subTextGrey,
                                ),
                              ),
                              const SizedBox(height: 12),
                              ElevatedButton.icon(
                                onPressed: () {
                                  _loadCashiersFromBackend(
                                    onUpdated: () {
                                      if (sheetCtx.mounted) {
                                        setSheetState(() {});
                                      }
                                    },
                                  );
                                },
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: darkGreen,
                                  foregroundColor: Colors.white,
                                ),
                                icon: const Icon(
                                  Icons.refresh_rounded,
                                  size: 18,
                                ),
                                label: const Text('Muat Ulang'),
                              ),
                            ],
                          ),
                        )
                      else
                        ...activeCashiers.map((k) {
                          final isSelected = (_currentKasirId != null &&
                                  _currentKasirId == k.id) ||
                              _currentKasir.toLowerCase() ==
                                  k.shortName.toLowerCase();
                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? const Color(0xFFEBF7EE)
                                  : const Color(0xFFF9FAFB),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: isSelected
                                    ? darkGreen
                                    : const Color(0xFFE5E7EB),
                                width: isSelected ? 1.5 : 1,
                              ),
                            ),
                            child: Material(
                              color: Colors.transparent,
                              borderRadius: BorderRadius.circular(14),
                              clipBehavior: Clip.antiAlias,
                              child: ListTile(
                                leading: Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: isSelected
                                        ? darkGreen
                                        : const Color(0xFFE5E7EB),
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    Icons.person_rounded,
                                    color: isSelected
                                        ? Colors.white
                                        : const Color(0xFF4B5563),
                                    size: 20,
                                  ),
                                ),
                                title: Row(
                                  children: [
                                    Text(
                                      k.name,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        color: isSelected ? darkGreen : textDark,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFE5E7EB),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        k.id,
                                        style: const TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                          color: Color(0xFF374151),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                subtitle: Text(
                                  '${k.shiftName} • ${k.shiftHours}',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: subTextGrey,
                                  ),
                                ),
                                trailing: isSelected
                                    ? const Icon(
                                        Icons.check_circle_rounded,
                                        color: darkGreen,
                                        size: 22,
                                      )
                                    : null,
                                onTap: () {
                                  _selectKasir(k);
                                  Navigator.pop(ctx);
                                },
                              ),
                            ),
                          );
                        }),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: bgDark,
        body: Stack(
          children: [
            // 1. Foto Ayam Geprek dengan aneka sambal & rempah di bagian atas hingga tengah-bawah
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: screenHeight * 0.69,
              child: Image.asset(
                'assets/images/login_bg_geprek.jpg',
                fit: BoxFit.cover,
                alignment: Alignment.topCenter,
                errorBuilder: (context, error, stackTrace) {
                  return Container(color: const Color(0xFF1A1E1B));
                },
              ),
            ),

            // 2. Overlay gelap tipis di atas + gradasi hitam pekat (#0D0E0D) yang diturunkan ke bawah
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.0, 0.22, 0.48, 0.59, 0.68, 1.0],
                    colors: [
                      bgDark.withValues(alpha: 0.35),
                      bgDark.withValues(alpha: 0.14),
                      bgDark.withValues(alpha: 0.22),
                      bgDark.withValues(alpha: 0.72),
                      bgDark,
                      bgDark,
                    ],
                  ),
                ),
              ),
            ),

            // 3. Konten Utama
            SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return SingleChildScrollView(
                    physics: const ClampingScrollPhysics(),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: constraints.maxHeight,
                      ),
                      child: IntrinsicHeight(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 24.0,
                            vertical: 14.0,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // Header 1: Pill Badge Tanggal & Jam WIB
                              Center(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 7,
                                  ),
                                  decoration: BoxDecoration(
                                    color: darkGreen,
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: warmCream.withValues(alpha: 0.65),
                                      width: 1.0,
                                    ),
                                  ),
                                  child: Text(
                                    '${_getFormattedDate()} • ${_getFormattedTime()}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                      color: Colors.white,
                                      letterSpacing: 0.2,
                                    ),
                                  ),
                                ),
                              ),

                              const SizedBox(height: 16),

                              // Header 2: Judul Brand Serif Tebal
                              Text(
                                'PrekDuaDara',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontFamily: 'serif',
                                  fontFamilyFallback: const [
                                    'Georgia',
                                    'Times New Roman',
                                    'serif',
                                  ],
                                  fontSize: 36,
                                  fontWeight: FontWeight.w700,
                                  color: warmCream,
                                  letterSpacing: -0.3,
                                  height: 1.15,
                                  shadows: [
                                    Shadow(
                                      color: Colors.black.withValues(alpha: 0.45),
                                      blurRadius: 12,
                                      offset: const Offset(0, 2),
                                    ),
                                  ],
                                ),
                              ),

                              // Ruang terbuka untuk menampilkan foto Ayam Geprek & mendorong kartu ke bawah
                              const SizedBox(height: 28),
                              const Spacer(),

                              // Avatar & Kartu Kasir Bertugas
                              Stack(
                                clipBehavior: Clip.none,
                                alignment: Alignment.topCenter,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.only(top: 46),
                                    child: Material(
                                      color: Colors.transparent,
                                      child: InkWell(
                                        onTap: _showGantiKasirDialog,
                                        borderRadius: BorderRadius.circular(22),
                                        child: Container(
                                          width: double.infinity,
                                          padding: const EdgeInsets.fromLTRB(
                                            20,
                                            58,
                                            20,
                                            22,
                                          ),
                                          decoration: BoxDecoration(
                                            color: cardCharcoal,
                                            borderRadius:
                                                BorderRadius.circular(22),
                                            border: Border.all(
                                              color: warmCream.withValues(
                                                alpha: 0.14,
                                              ),
                                              width: 1.0,
                                            ),
                                            boxShadow: [
                                              BoxShadow(
                                                color: Colors.black.withValues(
                                                  alpha: 0.35,
                                                ),
                                                blurRadius: 20,
                                                offset: const Offset(0, 8),
                                              ),
                                            ],
                                          ),
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              const Text(
                                                'KASIR BERTUGAS',
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: warmTerracotta,
                                                  letterSpacing: 1.4,
                                                ),
                                              ),
                                              const SizedBox(height: 8),
                                              Text(
                                                _currentKasir,
                                                textAlign: TextAlign.center,
                                                style: TextStyle(
                                                  fontSize: 26,
                                                  fontWeight: FontWeight.w700,
                                                  color: _currentKasir ==
                                                          'Pilih Kasir'
                                                      ? subTextLight
                                                      : warmCream,
                                                  letterSpacing: -0.2,
                                                ),
                                              ),
                                              if (_currentKasir !=
                                                  'Pilih Kasir') ...[
                                                const SizedBox(height: 10),
                                                Row(
                                                  mainAxisAlignment:
                                                      MainAxisAlignment.center,
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    const Icon(
                                                      Icons.access_time_rounded,
                                                      size: 15,
                                                      color: subTextLight,
                                                    ),
                                                    const SizedBox(width: 6),
                                                    Flexible(
                                                      child: Text(
                                                        '$_currentShift • $_currentShiftTime',
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: const TextStyle(
                                                          fontSize: 13,
                                                          fontWeight:
                                                              FontWeight.w500,
                                                          color: subTextLight,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),

                                  // Avatar Lingkaran Hijau Tua + Ring Terracotta
                                  Positioned(
                                    top: 0,
                                    child: Container(
                                      width: 92,
                                      height: 92,
                                      decoration: BoxDecoration(
                                        color: darkGreen,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: warmTerracotta,
                                          width: 2.5,
                                        ),
                                        boxShadow: [
                                          BoxShadow(
                                            color: Colors.black.withValues(
                                              alpha: 0.35,
                                            ),
                                            blurRadius: 16,
                                            offset: const Offset(0, 6),
                                          ),
                                        ],
                                      ),
                                      child: const Center(
                                        child: Icon(
                                          Icons.person_outline_rounded,
                                          size: 48,
                                          color: warmCream,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),

                              const SizedBox(height: 20),

                              // Tombol Aksi 1: MULAI SHIFT
                              ElevatedButton(
                                onPressed:
                                    _isStartingShift ? null : _handleMulaiShift,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: darkGreen,
                                  disabledBackgroundColor:
                                      darkGreen.withValues(alpha: 0.7),
                                  foregroundColor: warmCream,
                                  elevation: 0,
                                  fixedSize: const Size.fromHeight(52),
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 15),
                                  side: BorderSide(
                                    color: warmCream.withValues(alpha: 0.65),
                                    width: 1.1,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(28),
                                  ),
                                ),
                                child: _isStartingShift
                                    ? const Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2.0,
                                              color: warmCream,
                                            ),
                                          ),
                                          SizedBox(width: 10),
                                          Text(
                                            'MEMULAI SHIFT...',
                                            style: TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w600,
                                              letterSpacing: 0.4,
                                              color: warmCream,
                                            ),
                                          ),
                                        ],
                                      )
                                    : const Text(
                                        'MULAI SHIFT',
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                          letterSpacing: 0.4,
                                          color: warmCream,
                                        ),
                                      ),
                              ),

                              const SizedBox(height: 12),

                              // Tombol Aksi 2: Ganti Kasir / Pilih Kasir
                              OutlinedButton(
                                onPressed: _showGantiKasirDialog,
                                style: OutlinedButton.styleFrom(
                                  backgroundColor: const Color(0xFF141513),
                                  foregroundColor: warmCream,
                                  fixedSize: const Size.fromHeight(52),
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 15),
                                  side: BorderSide(
                                    color: warmCream.withValues(alpha: 0.55),
                                    width: 1.1,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(28),
                                  ),
                                ),
                                child: Text(
                                  _currentKasir == 'Pilih Kasir'
                                      ? 'PILIH KASIR'
                                      : 'GANTI KASIR',
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: 0.4,
                                    color: warmCream,
                                  ),
                                ),
                              ),

                              const SizedBox(height: 10),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PasskeyDialog extends StatefulWidget {
  final String cashierName;
  final String? cashierId;
  final String shiftName;
  final Future<Map<String, dynamic>> Function(
    String cashier,
    String? cashierId,
    String passkey,
  ) onVerify;

  const _PasskeyDialog({
    required this.cashierName,
    required this.cashierId,
    required this.shiftName,
    required this.onVerify,
  });

  @override
  State<_PasskeyDialog> createState() => _PasskeyDialogState();
}

class _PasskeyDialogState extends State<_PasskeyDialog> {
  final TextEditingController _passkeyController = TextEditingController();
  bool _obscurePasskey = true;
  bool _isSubmitting = false;
  String? _errorMessage;

  @override
  void dispose() {
    _passkeyController.dispose();
    super.dispose();
  }

  Future<void> _submitPasskey() async {
    if (_isSubmitting) return;

    final passkey = _passkeyController.text.replaceAll(RegExp(r'\D'), '');
    if (!RegExp(r'^\d{6}$').hasMatch(passkey)) {
      setState(() {
        _errorMessage = 'Passkey kasir wajib 6 digit angka.';
      });
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      final result = await widget
          .onVerify(widget.cashierName, widget.cashierId, passkey)
          .timeout(
            const Duration(seconds: 7),
            onTimeout: () => {
              'success': false,
              'message': 'Waktu verifikasi passkey habis. Coba lagi.',
            },
          );

      if (!mounted) return;

      if (result['success'] == true) {
        Navigator.of(context).pop(result);
        return;
      }

      final msg = result['message']?.toString().trim();
      setState(() {
        _isSubmitting = false;
        _errorMessage = (msg != null && msg.isNotEmpty)
            ? msg
            : 'Passkey tidak sesuai. Silakan coba lagi.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorMessage = 'Gagal memverifikasi passkey. Periksa koneksi server.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
      ),
      titlePadding: const EdgeInsets.fromLTRB(22, 22, 22, 8),
      contentPadding: const EdgeInsets.fromLTRB(22, 8, 22, 8),
      actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      title: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: const Color(0xFFFFF3E0),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.lock_outline_rounded,
              color: Color(0xFFEA8E18),
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Masukkan Passkey Kasir',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF2C1B18),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${widget.cashierName} • ${widget.shiftName}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFF6D5D55),
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Masukkan 6 digit angka passkey untuk memulai shift kasir.',
              style: TextStyle(
                fontSize: 12.5,
                color: Color(0xFF5D4037),
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              key: const Key('passkey_input_field'),
              controller: _passkeyController,
              autofocus: true,
              enabled: !_isSubmitting,
              keyboardType: TextInputType.number,
              obscureText: _obscurePasskey,
              maxLength: 6,
              textAlign: TextAlign.center,
              textInputAction: TextInputAction.done,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                letterSpacing: 6,
                color: Color(0xFF2C1B18),
              ),
              onChanged: (value) {
                final digitsOnly = value.replaceAll(RegExp(r'\D'), '');
                final clipped = digitsOnly.length > 6
                    ? digitsOnly.substring(0, 6)
                    : digitsOnly;
                if (clipped != value) {
                  _passkeyController.value = TextEditingValue(
                    text: clipped,
                    selection: TextSelection.collapsed(offset: clipped.length),
                  );
                }
                if (_errorMessage != null) {
                  setState(() => _errorMessage = null);
                }
              },
              onSubmitted: (_) => _submitPasskey(),
              decoration: InputDecoration(
                counterText: '',
                hintText: '••••••',
                hintStyle: const TextStyle(
                  color: Color(0xFFBDBDBD),
                  letterSpacing: 6,
                ),
                filled: true,
                fillColor: const Color(0xFFFAF7F2),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 14,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: Color(0xFFE0D6CC)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: Color(0xFFE0D6CC)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(
                    color: Color(0xFFEA8E18),
                    width: 1.8,
                  ),
                ),
                suffixIcon: IconButton(
                  key: const Key('passkey_visibility_toggle'),
                  tooltip:
                      _obscurePasskey ? 'Lihat Passkey' : 'Sembunyikan Passkey',
                  onPressed: _isSubmitting
                      ? null
                      : () {
                          setState(() {
                            _obscurePasskey = !_obscurePasskey;
                          });
                        },
                  icon: Icon(
                    _obscurePasskey
                        ? Icons.visibility_rounded
                        : Icons.visibility_off_rounded,
                    color: const Color(0xFF6D5D55),
                  ),
                ),
              ),
            ),
            if (_errorMessage != null) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEE2E2),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFFCA5A5)),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.error_outline_rounded,
                      size: 16,
                      color: Color(0xFFB91C1C),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _errorMessage!,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFFB91C1C),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed:
              _isSubmitting ? null : () => Navigator.of(context).pop(null),
          child: const Text(
            'Batal',
            style: TextStyle(
              fontWeight: FontWeight.w600,
              color: Color(0xFF6D5D55),
            ),
          ),
        ),
        ElevatedButton(
          key: const Key('passkey_submit_button'),
          onPressed: _isSubmitting ? null : _submitPasskey,
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFFEA8E18),
            foregroundColor: Colors.white,
            elevation: 0,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: _isSubmitting
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    color: Colors.white,
                  ),
                )
              : const Text(
                  'Masuk Shift',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
        ),
      ],
    );
  }
}

