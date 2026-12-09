import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/api_service.dart';
import '../services/secure_storage_service.dart';
import '../services/session_guard.dart';
import '../services/settings_service.dart';
import '../widget/app_drawer.dart';
import 'beranda.dart';
import 'transaksi.dart';

// Palette warna konsisten identitas web PrekDuaDara (selaras dengan Beranda & Log Transaksi)
const Color _warmCream = Color(0xFFF7F5EE);
const Color _cardWhite = Color(0xFFFFFFFF);
const Color _warmBorder = Color(0xFFEAE6DF);
const Color _deepForestGreen = Color(0xFF153B2B);
const Color _warmTerracotta = Color(0xFFD96B27);
const Color _textDark = Color(0xFF1C1917);
const Color _subTextGrey = Color(0xFF78716C);
const Color _dangerRed = Color(0xFFB91C1C);

class CatatanKasPage extends StatefulWidget {
  final String? currentKasir;
  final String? currentShift;
  final Future<DrawerExpenseListResult> Function({String period})? fetchExpenses;
  final Future<Map<String, dynamic>> Function({
    required String description,
    required int amount,
    String? cashierName,
  })? createExpense;
  final Future<Map<String, dynamic>> Function(int id)? deleteExpense;
  final Future<bool> Function(String cashier, int? expectedPasskeyVersion)?
      checkSessionActive;
  final Future<int?> Function()? readPasskeyVersion;
  final Future<void> Function()? clearSession;
  final Duration sessionCheckInterval;

  const CatatanKasPage({
    super.key,
    this.currentKasir,
    this.currentShift,
    this.fetchExpenses,
    this.createExpense,
    this.deleteExpense,
    this.checkSessionActive,
    this.readPasskeyVersion,
    this.clearSession,
    this.sessionCheckInterval = const Duration(seconds: 5),
  });

  @override
  State<CatatanKasPage> createState() => _CatatanKasPageState();
}

class _CatatanKasPageState extends State<CatatanKasPage>
    with WidgetsBindingObserver {
  static const List<String> _quickDescriptions = [
    'Es Batu',
    'Gas LPG',
    'Plastik / Kemasan',
    'Galon',
  ];

  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _descriptionController = TextEditingController();

  String? _savedKasir;
  String? _savedShift;
  Timer? _sessionTimer;
  bool _isAutoRedirecting = false;

  List<DrawerExpenseItem> _items = [];
  int _totalAmount = 0;
  bool _isLoading = true;
  bool _isSubmitting = false;
  int? _deletingId;
  String? _errorMessage;

  String get _effectiveKasir {
    if (widget.currentKasir != null &&
        widget.currentKasir!.trim().isNotEmpty &&
        widget.currentKasir != 'Pilih Kasir') {
      return widget.currentKasir!.trim();
    }
    if (_savedKasir != null && _savedKasir!.trim().isNotEmpty) {
      return _savedKasir!.trim();
    }
    return 'Kasir';
  }

  String get _effectiveShift {
    if (widget.currentShift != null &&
        widget.currentShift!.trim().isNotEmpty &&
        widget.currentShift != '-') {
      return widget.currentShift!.trim();
    }
    if (_savedShift != null && _savedShift!.trim().isNotEmpty) {
      return _savedShift!.trim();
    }
    final hour = DateTime.now().hour;
    if (hour >= 8 && hour < 12) return 'Shift Pagi';
    if (hour >= 12 && hour < 17) return 'Shift Siang';
    return 'Shift Malam';
  }

  String get _namaKasir =>
      _effectiveKasir.replaceAll(RegExp(r'\s*\(.*?\)'), '').trim();

  bool get _hasResolvedKasir =>
      (widget.currentKasir != null &&
          widget.currentKasir!.trim().isNotEmpty &&
          widget.currentKasir != 'Pilih Kasir') ||
      (_savedKasir != null &&
          _savedKasir!.trim().isNotEmpty &&
          _savedKasir != 'Pilih Kasir');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _resolveCashierSession();
    _loadExpenses();
    _sessionTimer = Timer.periodic(widget.sessionCheckInterval, (_) {
      if (mounted) {
        _checkActiveSession();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sessionTimer?.cancel();
    _amountController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      _checkActiveSession();
      _loadExpenses(silent: true);
    }
  }

  Future<void> _resolveCashierSession() async {
    if (widget.currentKasir != null &&
        widget.currentKasir!.trim().isNotEmpty &&
        widget.currentKasir != 'Pilih Kasir') {
      return;
    }
    final savedKasir = await SettingsService.getLastKasir();
    final secureStorage = SecureStorageService();
    final resolvedKasir = (savedKasir != null && savedKasir.trim().isNotEmpty)
        ? savedKasir.trim()
        : await secureStorage.getCurrentKasir();
    final resolvedShift = await secureStorage.getCurrentShift();

    if (mounted) {
      setState(() {
        if (resolvedKasir != null && resolvedKasir.trim().isNotEmpty) {
          _savedKasir = resolvedKasir.trim();
        }
        if (resolvedShift != null && resolvedShift.trim().isNotEmpty) {
          _savedShift = resolvedShift.trim();
        }
      });
    }
  }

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
        _sessionTimer?.cancel();
      },
    );
  }

  Future<void> _loadExpenses({bool silent = false}) async {
    if (!silent && mounted) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }

    final fetcher = widget.fetchExpenses ?? ApiService.ambilPengeluaranLaci;
    final result = await fetcher(period: 'today');

    if (!mounted) return;
    setState(() {
      _isLoading = false;
      if (result.success) {
        _items = result.items;
        _totalAmount = result.totalAmount;
        _errorMessage = null;
      } else {
        _errorMessage = result.message ?? 'Gagal memuat catatan kas hari ini.';
      }
    });
  }

  int _parseFormattedAmount(String raw) {
    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    return int.tryParse(digits) ?? 0;
  }

  String _formatRupiah(int amount) {
    final formatted = amount.abs().toString().replaceAllMapped(
          RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
          (Match m) => '${m[1]}.',
        );
    return amount < 0 ? '-Rp $formatted' : 'Rp $formatted';
  }

  String _todayDateLabel() {
    final nowWib = DateTime.now().toUtc().add(const Duration(hours: 7));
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
      'Des',
    ];
    return '${nowWib.day} ${months[nowWib.month - 1]} ${nowWib.year}';
  }

  void _showSnackBar(String message, {required bool isError}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: Colors.white,
          ),
        ),
        backgroundColor: isError ? _dangerRed : _deepForestGreen,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
      ),
    );
  }

  Future<void> _handleSubmitExpense() async {
    if (_isSubmitting) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final amount = _parseFormattedAmount(_amountController.text);
    final description = _descriptionController.text.trim();
    if (amount <= 0 || description.isEmpty) return;

    FocusScope.of(context).unfocus();
    setState(() => _isSubmitting = true);

    final creator = widget.createExpense ?? ApiService.simpanPengeluaranLaci;
    final res = await creator(
      description: description,
      amount: amount,
      cashierName: _namaKasir,
    );

    if (!mounted) return;
    setState(() => _isSubmitting = false);

    if (res['success'] == true) {
      _amountController.clear();
      _descriptionController.clear();
      _showSnackBar(
        res['message']?.toString() ?? 'Pengeluaran laci berhasil dicatat.',
        isError: false,
      );
      await _loadExpenses(silent: true);
    } else {
      _showSnackBar(
        res['message']?.toString() ?? 'Gagal menyimpan catatan kas.',
        isError: true,
      );
    }
  }

  Future<void> _confirmDeleteExpense(DrawerExpenseItem item) async {
    if (_deletingId != null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _cardWhite,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: _warmBorder, width: 1),
        ),
        title: const Text(
          'Hapus Catatan Kas?',
          style: TextStyle(
            fontFamily: 'serif',
            fontFamilyFallback: ['Georgia', 'Times New Roman', 'serif'],
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: _deepForestGreen,
          ),
        ),
        content: Text(
          'Hapus "${item.description}" sebesar ${_formatRupiah(item.amount)} dari daftar pengeluaran hari ini?',
          style: const TextStyle(
            fontSize: 13,
            color: _subTextGrey,
            height: 1.4,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text(
              'Batal',
              style: TextStyle(
                color: _subTextGrey,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: _dangerRed,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Hapus',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _deletingId = item.id);
    final deleter = widget.deleteExpense ?? ApiService.hapusPengeluaranLaci;
    final res = await deleter(item.id);

    if (!mounted) return;
    setState(() => _deletingId = null);

    if (res['success'] == true) {
      _showSnackBar(
        res['message']?.toString() ?? 'Catatan pengeluaran berhasil dihapus.',
        isError: false,
      );
      await _loadExpenses(silent: true);
    } else {
      _showSnackBar(
        res['message']?.toString() ?? 'Gagal menghapus catatan pengeluaran.',
        isError: true,
      );
    }
  }

  void _applyQuickDescription(String text) {
    setState(() {
      _descriptionController.text = text;
      _descriptionController.selection = TextSelection.collapsed(
        offset: text.length,
      );
    });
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
        backgroundColor: _warmCream,
        appBar: _buildAppBar(),
        endDrawer: AppDrawer(
          currentPage: 'catatan_kas',
          currentKasir: _effectiveKasir,
          currentShift: _effectiveShift,
        ),
        body: SafeArea(
          top: false,
          child: RefreshIndicator(
            onRefresh: () => _loadExpenses(),
            color: _deepForestGreen,
            backgroundColor: _cardWhite,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildSummaryCard(),
                  const SizedBox(height: 16),
                  _buildInputFormCard(),
                  const SizedBox(height: 18),
                  _buildHistoryHeader(),
                  const SizedBox(height: 10),
                  _buildHistoryList(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _handleBackToBeranda() {
    if (Navigator.canPop(context)) {
      Navigator.pop(context);
    } else {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (context) => BerandaPage(
            currentKasir: _effectiveKasir,
            currentShift: _effectiveShift,
          ),
        ),
      );
    }
  }

  PreferredSizeWidget _buildAppBar() {
    return AppBar(
      backgroundColor: _cardWhite,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleSpacing: 0,
      leading: IconButton(
        tooltip: 'Kembali ke Beranda',
        icon: const Icon(Icons.arrow_back_rounded, color: _deepForestGreen),
        onPressed: _handleBackToBeranda,
      ),
      title: const Text(
        'Catatan Kas',
        style: TextStyle(
          fontFamily: 'serif',
          fontFamilyFallback: ['Georgia', 'Times New Roman', 'serif'],
          fontSize: 23,
          fontWeight: FontWeight.w700,
          color: _deepForestGreen,
          letterSpacing: -0.3,
        ),
      ),
      actions: [
        HamburgerMenuButton(
          onTap: () {
            _scaffoldKey.currentState?.openEndDrawer();
          },
        ),
        const SizedBox(width: 6),
      ],
      bottom: const PreferredSize(
        preferredSize: Size.fromHeight(1),
        child: Divider(height: 1, thickness: 1, color: _warmBorder),
      ),
    );
  }

  Widget _buildSummaryCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _cardWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _warmBorder, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Expanded(
                child: Row(
                  children: [
                    Icon(
                      Icons.account_balance_wallet_outlined,
                      size: 18,
                      color: _warmTerracotta,
                    ),
                    SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        'Pengeluaran Laci Hari Ini',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: _deepForestGreen,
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
                  color: _warmCream,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: _warmBorder),
                ),
                child: Text(
                  _todayDateLabel(),
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF44403C),
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            _isLoading && _items.isEmpty
                ? 'Memuat...'
                : _formatRupiah(_totalAmount),
            style: const TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w800,
              color: _textDark,
              letterSpacing: -0.6,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    const Icon(
                      Icons.receipt_long_outlined,
                      size: 15,
                      color: _warmTerracotta,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        '${_items.length} Catatan Hari Ini',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: _subTextGrey,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: _warmCream,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: _warmBorder),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.person_outline_rounded,
                        size: 14,
                        color: _deepForestGreen,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          'Kasir: $_namaKasir',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: _deepForestGreen,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildInputFormCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _cardWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _warmBorder, width: 1),
      ),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(
                  Icons.edit_note_rounded,
                  size: 20,
                  color: _warmTerracotta,
                ),
                SizedBox(width: 6),
                Text(
                  'Catat Pengeluaran Laci',
                  style: TextStyle(
                    fontFamily: 'serif',
                    fontFamilyFallback: ['Georgia', 'Times New Roman', 'serif'],
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: _deepForestGreen,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Catat belanja dadakan atau pengeluaran kas langsung dari laci',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: _subTextGrey,
              ),
            ),
            const SizedBox(height: 14),

            // Field 1: Nominal Uang (Rp)
            const Text(
              'Nominal Uang (Rp)',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: _deepForestGreen,
              ),
            ),
            const SizedBox(height: 6),
            TextFormField(
              controller: _amountController,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.next,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                RibuanInputFormatter(),
              ],
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: _textDark,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
              decoration: InputDecoration(
                prefixText: 'Rp ',
                prefixStyle: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: _deepForestGreen,
                ),
                hintText: 'Contoh: 15.000',
                hintStyle: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFFA8A29E),
                ),
                filled: true,
                fillColor: _warmCream,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 13,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: _warmBorder, width: 1.2),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide:
                      const BorderSide(color: _deepForestGreen, width: 1.6),
                ),
                errorBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: _dangerRed, width: 1.2),
                ),
                focusedErrorBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: _dangerRed, width: 1.6),
                ),
              ),
              validator: (val) {
                final amount = _parseFormattedAmount(val ?? '');
                if (amount <= 0) {
                  return 'Nominal uang wajib diisi dan lebih dari Rp 0';
                }
                return null;
              },
            ),
            const SizedBox(height: 14),

            // Field 2: Keterangan Penggunaan Uang
            const Text(
              'Keterangan Penggunaan Uang',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: _deepForestGreen,
              ),
            ),
            const SizedBox(height: 6),
            TextFormField(
              controller: _descriptionController,
              keyboardType: TextInputType.text,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              maxLength: 255,
              onFieldSubmitted: (_) => _handleSubmitExpense(),
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: _textDark,
              ),
              decoration: InputDecoration(
                counterText: '',
                hintText: 'Misal: Beli es batu 2 bungkus, tukar gas 3kg',
                hintStyle: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFFA8A29E),
                ),
                filled: true,
                fillColor: _warmCream,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 13,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: _warmBorder, width: 1.2),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide:
                      const BorderSide(color: _deepForestGreen, width: 1.6),
                ),
                errorBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: _dangerRed, width: 1.2),
                ),
                focusedErrorBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: _dangerRed, width: 1.6),
                ),
              ),
              validator: (val) {
                if (val == null || val.trim().isEmpty) {
                  return 'Keterangan penggunaan uang wajib diisi';
                }
                return null;
              },
            ),
            const SizedBox(height: 10),

            // Pilihan cepat (quick chips)
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: _quickDescriptions.map((label) {
                final isSelected = _descriptionController.text.trim().toLowerCase() ==
                    label.toLowerCase();
                return InkWell(
                  onTap: () => _applyQuickDescription(label),
                  borderRadius: BorderRadius.circular(999),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? const Color(0xFFFFF1E6)
                          : _warmCream,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: isSelected ? _warmTerracotta : _warmBorder,
                      ),
                    ),
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: isSelected
                            ? const Color(0xFFB85316)
                            : const Color(0xFF44403C),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 16),

            // Tombol Simpan Catatan
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton.icon(
                onPressed: _isSubmitting ? null : _handleSubmitExpense,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _deepForestGreen,
                  foregroundColor: _warmCream,
                  disabledBackgroundColor:
                      _deepForestGreen.withValues(alpha: 0.65),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                icon: _isSubmitting
                    ? const SizedBox(
                        width: 17,
                        height: 17,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: _warmCream,
                        ),
                      )
                    : const Icon(
                        Icons.save_rounded,
                        size: 18,
                        color: _warmCream,
                      ),
                label: Text(
                  _isSubmitting ? 'Menyimpan...' : 'Simpan Catatan',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.3,
                    color: _warmCream,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHistoryHeader() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        const Expanded(
          child: Text(
            'Riwayat Catatan Hari Ini',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'serif',
              fontFamilyFallback: ['Georgia', 'Times New Roman', 'serif'],
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: _deepForestGreen,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: _cardWhite,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: _warmBorder),
          ),
          child: Text(
            '${_items.length} item',
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: _deepForestGreen,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHistoryList() {
    if (_isLoading && _items.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 16),
        decoration: BoxDecoration(
          color: _cardWhite,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _warmBorder),
        ),
        child: const Column(
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: _deepForestGreen,
              ),
            ),
            SizedBox(height: 10),
            Text(
              'Memuat catatan kas hari ini...',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: _subTextGrey,
              ),
            ),
          ],
        ),
      );
    }

    if (_errorMessage != null && _items.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
        decoration: BoxDecoration(
          color: _cardWhite,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _warmBorder),
        ),
        child: Column(
          children: [
            const Icon(
              Icons.wifi_off_rounded,
              size: 40,
              color: _warmTerracotta,
            ),
            const SizedBox(height: 8),
            Text(
              _errorMessage!,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: _textDark,
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => _loadExpenses(),
              style: OutlinedButton.styleFrom(
                foregroundColor: _deepForestGreen,
                side: const BorderSide(color: _deepForestGreen),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text(
                'Coba Lagi',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      );
    }

    if (_items.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 16),
        decoration: BoxDecoration(
          color: _cardWhite,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _warmBorder),
        ),
        child: Column(
          children: [
            Icon(
              Icons.account_balance_wallet_outlined,
              size: 44,
              color: _subTextGrey.withValues(alpha: 0.55),
            ),
            const SizedBox(height: 10),
            const Text(
              'Belum ada catatan pengeluaran hari ini',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                color: _deepForestGreen,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Gunakan formulir di atas untuk mencatat belanja dadakan seperti es batu, gas, atau plastik.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: _subTextGrey,
                height: 1.4,
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      children: _items
          .map(
            (item) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _buildExpenseItemCard(item),
            ),
          )
          .toList(),
    );
  }

  Widget _buildExpenseItemCard(DrawerExpenseItem item) {
    final bool isDeleting = _deletingId == item.id;
    final String cashierLabel =
        (item.cashierName != null && item.cashierName!.isNotEmpty)
            ? item.cashierName!
            : 'Kasir';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _cardWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _warmBorder, width: 1),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: const Color(0xFFFFF1E6),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.payments_outlined,
              color: _warmTerracotta,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.description,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: _textDark,
                  ),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.schedule_rounded,
                          size: 13,
                          color: _subTextGrey,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          item.formattedTimeWib,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: _subTextGrey,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                    const Text(
                      '•',
                      style: TextStyle(fontSize: 11, color: _subTextGrey),
                    ),
                    Text(
                      'Kasir: $cashierLabel',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: _subTextGrey,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                _formatRupiah(item.amount),
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFFB85316),
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 2),
              SizedBox(
                width: 32,
                height: 32,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  tooltip: 'Hapus catatan',
                  onPressed: isDeleting ? null : () => _confirmDeleteExpense(item),
                  icon: isDeleting
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: _dangerRed,
                          ),
                        )
                      : const Icon(
                          Icons.delete_outline_rounded,
                          size: 19,
                          color: _dangerRed,
                        ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
