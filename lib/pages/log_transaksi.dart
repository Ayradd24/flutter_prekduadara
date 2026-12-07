import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/api_service.dart';
import '../services/order_state_service.dart';
import '../services/receipt_service.dart';
import '../services/secure_storage_service.dart';
import '../services/session_guard.dart';
import '../services/settings_service.dart';
import '../widget/app_bottom_nav_bar.dart';
import '../widget/app_drawer.dart';
import 'login.dart';
import 'beranda.dart';

// Palette warna konsisten identitas web PrekDuaDara (selaras dengan Beranda)
const Color warmCream = Color(0xFFF7F5EE);
const Color cardWhite = Color(0xFFFFFFFF);
const Color warmBorder = Color(0xFFEAE6DF);
const Color deepForestGreen = Color(0xFF153B2B);
const Color warmTerracotta = Color(0xFFD96B27);
const Color textDark = Color(0xFF1C1917);
const Color subTextGrey = Color(0xFF78716C);
const Color onlinePillBg = Color(0xFFDCFCE7);
const Color onlinePillGreen = Color(0xFF15803D);
const Color logoutRed = Color(0xFFB91C1C);

class TransactionItemDetail {
  final String name;
  final int quantity;
  final int price;
  final String? sambal;

  TransactionItemDetail({
    required this.name,
    required this.quantity,
    required this.price,
    this.sambal,
  });
}

class TransactionItem {
  final String id;
  final String time;
  final String status;
  final String items;
  final String paymentMethod;
  final String cashier;
  final String orderType; // 'dine_in' | 'takeaway'
  final int totalAmount;
  final int subtotal;
  final int packagingFee;
  final int roundingAmount;
  final int tax;
  final int cashReceived;
  final int change;
  final String? notes;
  final List<TransactionItemDetail> details;
  final bool isToday;
  final bool isCurrentShift;
  final String? date;

  TransactionItem({
    required this.id,
    required this.time,
    required this.status,
    required this.items,
    required this.paymentMethod,
    required this.cashier,
    this.orderType = 'dine_in',
    required this.totalAmount,
    required this.subtotal,
    this.packagingFee = 0,
    this.roundingAmount = 0,
    required this.tax,
    this.cashReceived = 0,
    this.change = 0,
    this.notes,
    required this.details,
    this.isToday = true,
    this.isCurrentShift = true,
    this.date,
  });

  bool get isTakeaway => orderType == 'takeaway';
  String get orderTypeLabel => isTakeaway ? 'Takeaway' : 'Dine-In';
  bool get hasNotes => notes != null && notes!.trim().isNotEmpty;
}

class LogTransaksiPage extends StatefulWidget {
  final String? currentKasir;
  final String? currentShift;
  final Future<bool> Function(String cashier, int? expectedPasskeyVersion)?
      checkSessionActive;
  final Future<int?> Function()? readPasskeyVersion;
  final Future<void> Function()? clearSession;
  final Duration sessionCheckInterval;

  const LogTransaksiPage({
    super.key,
    this.currentKasir,
    this.currentShift,
    this.checkSessionActive,
    this.readPasskeyVersion,
    this.clearSession,
    this.sessionCheckInterval = const Duration(seconds: 5),
  });

  @override
  State<LogTransaksiPage> createState() => _LogTransaksiPageState();
}

class _LogTransaksiPageState extends State<LogTransaksiPage>
    with WidgetsBindingObserver {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  String _selectedFilter = 'Semua';
  String _periodFilter = 'Saat Ini'; // 'Saat Ini' (pendapatan shift aktif) atau 'Hari Ini' (pendapatan hari itu)

  final Set<String> _expandedTrxIds = {};

  List<TransactionItem> _transactions = [];
  bool _isLoading = true;
  StoreSettingsConfig _storeSettings = const StoreSettingsConfig();

  // Stats Saat Ini (shift aktif saat ini)
  int _shiftOmset = 0;
  int _shiftCount = 0;
  int _shiftTunaiOmset = 0;
  int _shiftTunaiCount = 0;
  int _shiftQrisOmset = 0;
  int _shiftQrisCount = 0;

  // Stats Hari Ini (seluruh transaksi hari itu)
  int _todayOmset = 0;
  int _todayCount = 0;
  int _todayTunaiOmset = 0;
  int _todayTunaiCount = 0;
  int _todayQrisOmset = 0;
  int _todayQrisCount = 0;

  int get _totalOmset => _periodFilter == 'Saat Ini' ? _shiftOmset : _todayOmset;
  int get _totalCount => _periodFilter == 'Saat Ini' ? _shiftCount : _todayCount;
  int get _tunaiOmset => _periodFilter == 'Saat Ini' ? _shiftTunaiOmset : _todayTunaiOmset;
  int get _tunaiCount => _periodFilter == 'Saat Ini' ? _shiftTunaiCount : _todayTunaiCount;
  int get _qrisOmset => _periodFilter == 'Saat Ini' ? _shiftQrisOmset : _todayQrisOmset;
  int get _qrisCount => _periodFilter == 'Saat Ini' ? _shiftQrisCount : _todayQrisCount;

  Timer? _refreshTimer;
  Timer? _sessionTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SettingsService.getLastKasir().then((k) async {
      final resolved = (k != null && k.isNotEmpty)
          ? k
          : await SecureStorageService().getCurrentKasir();
      if (resolved != null && resolved.isNotEmpty && mounted) {
        setState(() => _savedKasir = resolved);
      }
    });
    ApiService.ambilPengaturanToko().then((cfg) {
      if (mounted) setState(() => _storeSettings = cfg);
    });
    _fetchTransactions();
    _refreshTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (mounted) {
        _fetchTransactions();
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
      (widget.currentKasir != null &&
          widget.currentKasir!.isNotEmpty &&
          widget.currentKasir != 'Pilih Kasir') ||
      (_savedKasir != null &&
          _savedKasir!.isNotEmpty &&
          _savedKasir != 'Pilih Kasir');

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
        _refreshTimer?.cancel();
        _sessionTimer?.cancel();
      },
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _refreshTimer?.cancel();
    _sessionTimer?.cancel();
    super.dispose();
  }

  Future<void> _fetchTransactions() async {
    if (_transactions.isEmpty) {
      setState(() => _isLoading = true);
    }
    try {
      final list = await ApiService.ambilRiwayatTransaksi();
      int sOmset = 0;
      int sCount = 0;
      int sTunai = 0;
      int sTunaiC = 0;
      int sQris = 0;
      int sQrisC = 0;

      int tOmset = 0;
      int tCount = 0;
      int tTunai = 0;
      int tTunaiC = 0;
      int tQris = 0;
      int tQrisC = 0;

      List<TransactionItem> parsedList = [];
      for (var tx in list) {
        if (tx is Map) {
          final isTxToday = OmsetSummary.isToday(tx['created_at']);
          final txCashier = tx['cashier']?.toString();

          bool isTxCurrentShift = false;
          if (isTxToday) {
            if (OmsetSummary.isCashierMatch(txCashier, _namaKasir)) {
              isTxCurrentShift = true;
            } else if (OmsetSummary.isDifferentCashier(txCashier, _namaKasir)) {
              isTxCurrentShift = false;
            } else {
              final txShift = OmsetSummary.getShiftName(
                tx['created_at'],
                timeStr: tx['time']?.toString(),
                cashier: txCashier,
              );
              isTxCurrentShift = OmsetSummary.isShiftMatch(txShift, _effectiveShift);
            }
          }

          final amount = int.tryParse(tx['total']?.toString() ?? '0') ?? 0;
          final rawMethod = (tx['paymentMethod'] ?? 'TUNAI').toString().toUpperCase();
          final method = rawMethod.contains('QRIS') ? 'QRIS' : 'TUNAI';

          // Akumulasi Hari Ini (semua transaksi hari itu)
          if (isTxToday) {
            tOmset += amount;
            tCount++;
            if (method == 'TUNAI') {
              tTunai += amount;
              tTunaiC++;
            } else {
              tQris += amount;
              tQrisC++;
            }
          }

          // Akumulasi Saat Ini (khusus shift aktif saat ini)
          if (isTxCurrentShift) {
            sOmset += amount;
            sCount++;
            if (method == 'TUNAI') {
              sTunai += amount;
              sTunaiC++;
            } else {
              sQris += amount;
              sQrisC++;
            }
          }

          // Parse details
          List<TransactionItemDetail> details = [];
          final rawItems = tx['items'];
          if (rawItems is List) {
            for (var it in rawItems) {
              if (it is Map) {
                details.add(TransactionItemDetail(
                  name: it['name']?.toString() ?? 'Menu',
                  quantity: int.tryParse(it['quantity']?.toString() ?? '1') ?? 1,
                  price: int.tryParse(it['price']?.toString() ?? '0') ?? 0,
                  sambal: it['sambal']?.toString(),
                ));
              }
            }
          } else if (rawItems is String) {
            try {
              final decoded = jsonDecode(rawItems);
              if (decoded is List) {
                for (var it in decoded) {
                  if (it is Map) {
                    details.add(TransactionItemDetail(
                      name: it['name']?.toString() ?? 'Menu',
                      quantity: int.tryParse(it['quantity']?.toString() ?? '1') ?? 1,
                      price: int.tryParse(it['price']?.toString() ?? '0') ?? 0,
                      sambal: it['sambal']?.toString(),
                    ));
                  }
                }
              }
            } catch (_) {}
          }

          if (details.isEmpty) {
            details.add(TransactionItemDetail(
              name: tx['itemsSummary']?.toString() ?? 'Pesanan PrekDuaDara',
              quantity: int.tryParse(tx['totalItems']?.toString() ?? '1') ?? 1,
              price: amount,
            ));
          }

          final rawId = tx['id']?.toString() ?? 'TRX-???';
          final id = rawId.startsWith('#') ? rawId : '#$rawId';
          final cashierName = tx['cashier']?.toString() ?? _namaKasir;

          // Format tanggal transaksi
          String? dateStr;
          if (tx['created_at'] != null) {
            final dt = DateTime.tryParse(tx['created_at'].toString())?.toLocal();
            if (dt != null) {
              dateStr = '${dt.day}/${dt.month}/${dt.year}';
            }
          }

          int? parseOptionalInt(dynamic raw) {
            if (raw == null) return null;
            if (raw is int) return raw;
            if (raw is num) return raw.toInt();
            return int.tryParse(raw.toString());
          }

          final int? rawCashReceived =
              parseOptionalInt(tx['cash_received']) ??
              parseOptionalInt(tx['amount_paid']) ??
              parseOptionalInt(tx['cashReceived']) ??
              parseOptionalInt(tx['amountPaid']) ??
              parseOptionalInt(tx['bayar']);
          final int? rawChangeAmount =
              parseOptionalInt(tx['change_amount']) ??
              parseOptionalInt(tx['changeAmount']) ??
              parseOptionalInt(tx['kembalian']) ??
              parseOptionalInt(tx['change']);

          final String rawOrderType =
              (tx['order_type'] ?? tx['orderType'] ?? 'dine_in')
                  .toString()
                  .trim()
                  .toLowerCase();
          final String normalizedOrderType =
              (rawOrderType == 'takeaway' ||
                      rawOrderType == 'take_away' ||
                      rawOrderType == 'bungkus')
                  ? 'takeaway'
                  : 'dine_in';

          final int packagingFeeVal =
              parseOptionalInt(tx['packaging_fee']) ??
              parseOptionalInt(tx['packagingFee']) ??
              0;
          final int roundingAmountVal =
              parseOptionalInt(tx['rounding_amount']) ??
              parseOptionalInt(tx['roundingAmount']) ??
              0;
          final int totalAmountVal =
              parseOptionalInt(tx['total_amount']) ??
              parseOptionalInt(tx['totalAmount']) ??
              amount;
          final int subtotalVal =
              parseOptionalInt(tx['subtotal']) ??
              (totalAmountVal - packagingFeeVal - roundingAmountVal)
                  .clamp(0, totalAmountVal);

          final String? rawNotesStr =
              (tx['notes'] ?? tx['note'] ?? tx['catatan'])?.toString().trim();
          final String? notesVal =
              (rawNotesStr != null && rawNotesStr.isNotEmpty)
                  ? rawNotesStr
                  : null;

          final int cashReceivedVal =
              method == 'QRIS' ? totalAmountVal : (rawCashReceived ?? totalAmountVal);
          final int changeVal = method == 'QRIS'
              ? 0
              : (rawChangeAmount ??
                  (cashReceivedVal > totalAmountVal
                      ? cashReceivedVal - totalAmountVal
                      : 0));

          parsedList.add(TransactionItem(
            id: id,
            time: tx['time']?.toString() ?? '12:00',
            status: 'LUNAS',
            items: tx['itemsSummary']?.toString() ?? 'Pesanan PrekDuaDara',
            paymentMethod: method,
            cashier: 'Kasir: $cashierName',
            orderType: normalizedOrderType,
            totalAmount: totalAmountVal,
            subtotal: subtotalVal,
            packagingFee: packagingFeeVal,
            roundingAmount: roundingAmountVal,
            tax: 0,
            cashReceived: cashReceivedVal,
            change: changeVal,
            notes: notesVal,
            details: details,
            isToday: isTxToday,
            isCurrentShift: isTxCurrentShift,
            date: dateStr,
          ));
        }
      }

      if (mounted) {
        setState(() {
          _transactions = parsedList;
          _shiftOmset = sOmset;
          _shiftCount = sCount;
          _shiftTunaiOmset = sTunai;
          _shiftTunaiCount = sTunaiC;
          _shiftQrisOmset = sQris;
          _shiftQrisCount = sQrisC;

          _todayOmset = tOmset;
          _todayCount = tCount;
          _todayTunaiOmset = tTunai;
          _todayTunaiCount = tTunaiC;
          _todayQrisOmset = tQris;
          _todayQrisCount = tQrisC;

          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('Error fetch transactions in LogTransaksi: $e');
      if (mounted) setState(() => _isLoading = false);
    }
  }

  String? _savedKasir;

  String get _effectiveKasir {
    if (widget.currentKasir != null &&
        widget.currentKasir!.isNotEmpty &&
        widget.currentKasir != 'Pilih Kasir') {
      return widget.currentKasir!;
    }
    if (_savedKasir != null && _savedKasir!.isNotEmpty) {
      return _savedKasir!;
    }
    return 'Kasir';
  }

  String get _effectiveShift {
    if (widget.currentShift != null &&
        widget.currentShift!.isNotEmpty &&
        widget.currentShift != '-') {
      return widget.currentShift!;
    }
    final hour = DateTime.now().hour;
    if (hour >= 8 && hour < 12) return 'Shift Pagi';
    if (hour >= 12 && hour < 17) return 'Shift Siang';
    return 'Shift Malam';
  }

  String get _namaKasir =>
      _effectiveKasir.replaceAll(RegExp(r'\s*\(.*?\)'), '').trim();

  String _formatCurrency(int amount) {
    final isNeg = amount < 0;
    final formatted = amount.abs().toString().replaceAllMapped(
          RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
          (Match m) => '${m[1]}.',
        );
    return isNeg ? '-Rp $formatted' : 'Rp $formatted';
  }

  String _formatSignedCurrency(int amount) {
    if (amount > 0) return '+${_formatCurrency(amount)}';
    return _formatCurrency(amount);
  }

  void _handleReprintReceipt(TransactionItem trx) {
    final receiptData = ReceiptData(
      receiptId: trx.id,
      time: trx.time,
      date: trx.date,
      cashier: trx.cashier,
      orderType: trx.orderType,
      paymentMethod: trx.paymentMethod,
      items: trx.details
          .map(
            (d) => ReceiptLineItem(
              name: d.name,
              quantity: d.quantity,
              price: d.price,
              sambal: d.sambal,
            ),
          )
          .toList(),
      subtotal: trx.subtotal,
      packagingFee: trx.packagingFee,
      roundingAmount: trx.roundingAmount,
      totalAmount: trx.totalAmount,
      cashReceived: trx.cashReceived,
      changeAmount: trx.change,
      notes: trx.notes,
      storeName: _storeSettings.namaWarung,
      storeAddress: _storeSettings.alamat,
      storeFooter: _storeSettings.pesanFooter,
    );

    ReceiptService.showReceiptPreviewDialog(
      context: context,
      data: receiptData,
      primaryGreen: deepForestGreen,
    );
  }

  void _handleCloseShift() {
    final navigator = Navigator.of(context, rootNavigator: true);
    final messenger = ScaffoldMessenger.of(context);
    bool isClosing = false;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: cardWhite,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: warmBorder, width: 1),
          ),
          title: const Text(
            'Konfirmasi Tutup Shift',
            style: TextStyle(
              fontFamily: 'serif',
              fontFamilyFallback: ['Georgia', 'Times New Roman', 'serif'],
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: deepForestGreen,
            ),
          ),
          content: const Text(
            'Apakah Anda yakin ingin menutup shift saat ini? Total omset dan transaksi akan direkap secara otomatis.',
            style: TextStyle(fontSize: 13, color: subTextGrey),
          ),
          actions: [
            TextButton(
              onPressed: isClosing ? null : () => Navigator.pop(ctx),
              child: const Text(
                'Batal',
                style: TextStyle(
                  color: subTextGrey,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: logoutRed,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: isClosing
                  ? null
                  : () async {
                      setDialogState(() => isClosing = true);
                      OrderStateService.clearOrder();
                      // Sinkronkan status kasir menjadi Standby di backend MariaDB
                      final synced = await ApiService.logoutKasir(_effectiveKasir);
                      // Hapus sesi kasir aktif secara aman
                      await SecureStorageService().deleteAuthToken();

                      navigator.pushAndRemoveUntil(
                        MaterialPageRoute(
                          builder: (_) => const LoginPage(),
                        ),
                        (route) => false,
                      );
                      messenger.showSnackBar(
                        SnackBar(
                          content: Text(
                            synced
                                ? 'Shift berhasil ditutup!'
                                : 'Shift ditutup (gagal sinkron ke server, cek koneksi)',
                          ),
                          duration: const Duration(seconds: 2),
                          backgroundColor: synced
                              ? deepForestGreen
                              : warmTerracotta,
                        ),
                      );
                    },
              child: isClosing
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Text(
                      'Tutup Shift',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final periodList = _periodFilter == 'Saat Ini'
        ? _transactions.where((t) => t.isCurrentShift).toList()
        : _transactions.where((t) => t.isToday).toList();

    final filteredList = _selectedFilter == 'Semua'
        ? periodList
        : periodList
            .where((t) => t.paymentMethod.toUpperCase() == _selectedFilter.toUpperCase())
            .toList();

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
          currentPage: 'log_transaksi',
          currentKasir: _effectiveKasir,
          currentShift: _effectiveShift,
        ),
        bottomNavigationBar: AppBottomNavBar(
          currentIndex: 1,
          currentKasir: _effectiveKasir,
          currentShift: _effectiveShift,
        ),
        body: Column(
          children: [
            // 1. Header Bar (Putih bersih dengan border hangat tipis)
            _buildHeader(),

            // 2. Scrollable Content
            Expanded(
              child: SafeArea(
                top: false,
                child: RefreshIndicator(
                  onRefresh: _fetchTransactions,
                  color: deepForestGreen,
                  backgroundColor: cardWhite,
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(
                      parent: BouncingScrollPhysics(),
                    ),
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Tombol Kembali ke Beranda
                        _buildSubHeaderRow(),
                        const SizedBox(height: 14),

                        // Pesanan Harian Title & Date
                        _buildPesananHarianRow(),
                        const SizedBox(height: 14),

                        // Total Omset Card
                        _buildOmsetCard(),
                        const SizedBox(height: 16),

                        // Filter Chips (Semua, Tunai, QRIS)
                        _buildFilterChips(),
                        const SizedBox(height: 14),

                        // Transactions List / Loading / Empty
                        if (_isLoading)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 40),
                            child: Center(
                              child: CircularProgressIndicator(
                                color: deepForestGreen,
                              ),
                            ),
                          )
                        else if (filteredList.isEmpty)
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 16),
                            decoration: BoxDecoration(
                              color: cardWhite,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: warmBorder, width: 1),
                            ),
                            child: Column(
                              children: [
                                Icon(
                                  Icons.receipt_long_outlined,
                                  size: 46,
                                  color: subTextGrey.withValues(alpha: 0.55),
                                ),
                                const SizedBox(height: 10),
                                const Text(
                                  'Belum ada transaksi',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: deepForestGreen,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  _selectedFilter == 'Semua'
                                      ? (_periodFilter == 'Saat Ini'
                                          ? 'Belum ada transaksi pada shift ini ($_effectiveShift)'
                                          : 'Belum ada transaksi hari ini')
                                      : 'Tidak ada transaksi dengan metode $_selectedFilter',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(fontSize: 12, color: subTextGrey),
                                ),
                              ],
                            ),
                          )
                        else
                          ...filteredList.map((trx) => Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: _buildTransactionCard(trx),
                              )),

                        const SizedBox(height: 12),

                        // Validasi Akhir Shift Section
                        _buildValidasiShiftSection(),
                        const SizedBox(height: 12),
                      ],
                    ),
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
            'Log Transaksi',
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

  // --- Sub Header: Tombol Kembali ke Beranda ---
  Widget _buildSubHeaderRow() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () {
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
            },
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: cardWhite,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: warmBorder, width: 1),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.arrow_back_rounded,
                    size: 15,
                    color: deepForestGreen,
                  ),
                  SizedBox(width: 6),
                  Text(
                    'Kembali ke Beranda',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: deepForestGreen,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPeriodTab(String label, IconData icon, int count) {
    final isSelected = _periodFilter == label;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          setState(() {
            _periodFilter = label;
          });
        },
        borderRadius: BorderRadius.circular(999),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: isSelected ? deepForestGreen : cardWhite,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: isSelected ? deepForestGreen : warmBorder,
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 14,
                color: isSelected ? warmCream : const Color(0xFF44403C),
              ),
              const SizedBox(width: 6),
              Text(
                '$label ($count)',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                  color: isSelected ? warmCream : const Color(0xFF44403C),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // --- Pesanan Harian Row ---
  Widget _buildPesananHarianRow() {
    final now = DateTime.now();
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];
    final dateStr = '${now.day} ${months[now.month - 1]} ${now.year}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Text(
                _periodFilter == 'Saat Ini' ? 'Pesanan Shift Saat Ini' : 'Pesanan Hari Ini',
                style: const TextStyle(
                  fontFamily: 'serif',
                  fontFamilyFallback: ['Georgia', 'Times New Roman', 'serif'],
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                  color: deepForestGreen,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
              decoration: BoxDecoration(
                color: cardWhite,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: warmBorder, width: 1),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.calendar_today_outlined, size: 13.5, color: warmTerracotta),
                  const SizedBox(width: 6),
                  Text(
                    dateStr,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: deepForestGreen,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            _buildPeriodTab('Saat Ini', Icons.access_time_rounded, _shiftCount),
            const SizedBox(width: 8),
            _buildPeriodTab('Hari Ini', Icons.calendar_today_rounded, _todayCount),
          ],
        ),
      ],
    );
  }

  // --- Total Omset Card ---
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
              Row(
                children: [
                  const Icon(
                    Icons.insert_chart_outlined_rounded,
                    size: 18,
                    color: deepForestGreen,
                  ),
                  const SizedBox(width: 7),
                  Text(
                    _periodFilter == 'Saat Ini' ? 'Omset Shift Saat Ini' : 'Total Omset Hari Ini',
                    style: const TextStyle(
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
                  _periodFilter == 'Saat Ini' ? _effectiveShift : 'Hari Ini',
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

          // Total Amount
          Text(
            _isLoading ? 'Memuat...' : _formatCurrency(_totalOmset),
            style: const TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w800,
              color: textDark,
              letterSpacing: -0.6,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 4),

          // Status Row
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

          // Multi-segment Bar (Tunai Deep Forest Green + QRIS Warm Terracotta)
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: SizedBox(
              height: 8,
              child: Row(
                children: [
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

  // --- Filter Chips ---
  Widget _buildFilterChips() {
    final chips = [
      {'label': 'Semua ($_totalCount)', 'key': 'Semua'},
      {'label': 'Tunai ($_tunaiCount)', 'key': 'Tunai'},
      {'label': 'QRIS ($_qrisCount)', 'key': 'QRIS'},
    ];

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: chips.map((c) {
          final isSelected = _selectedFilter == c['key'];
          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () {
                  setState(() {
                    _selectedFilter = c['key']!;
                  });
                },
                borderRadius: BorderRadius.circular(999),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 7),
                  decoration: BoxDecoration(
                    color: isSelected ? deepForestGreen : cardWhite,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: isSelected ? deepForestGreen : warmBorder,
                      width: 1,
                    ),
                  ),
                  child: Text(
                    c['label']!,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                      color: isSelected ? Colors.white : const Color(0xFF44403C),
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildDetailRow({
    required String label,
    required String value,
    bool isBold = false,
    bool highlightValue = false,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: isBold ? 12.5 : 12,
            fontWeight: isBold ? FontWeight.w700 : FontWeight.w500,
            color: isBold ? deepForestGreen : subTextGrey,
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: isBold ? 13 : 12,
            fontWeight: isBold ? FontWeight.w800 : FontWeight.w600,
            color: highlightValue
                ? deepForestGreen
                : (isBold ? textDark : const Color(0xFF44403C)),
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }

  // --- Transaction Card ---
  Widget _buildTransactionCard(TransactionItem trx) {
    final isExpanded = _expandedTrxIds.contains(trx.id);

    return Container(
      decoration: BoxDecoration(
        color: cardWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isExpanded
              ? deepForestGreen.withValues(alpha: 0.45)
              : warmBorder,
          width: isExpanded ? 1.3 : 1,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () {
            setState(() {
              if (isExpanded) {
                _expandedTrxIds.remove(trx.id);
              } else {
                _expandedTrxIds.add(trx.id);
              }
            });
          },
          child: Padding(
            padding: const EdgeInsets.all(15),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Top Row: ID, Time, LUNAS badge, and dropdown indicator arrow
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Text(
                            trx.id,
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w800,
                              color: textDark,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 6),
                            child: Text(
                              '•',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: subTextGrey,
                              ),
                            ),
                          ),
                          Flexible(
                            child: Text(
                              trx.isToday || trx.date == null
                                  ? trx.time
                                  : '${trx.date} • ${trx.time}',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: subTextGrey,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 9, vertical: 3.5),
                          decoration: BoxDecoration(
                            color: onlinePillBg,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            trx.status,
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: onlinePillGreen,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        AnimatedRotation(
                          turns: isExpanded ? 0.5 : 0.0,
                          duration: const Duration(milliseconds: 200),
                          child: const Icon(
                            Icons.keyboard_arrow_down_rounded,
                            size: 20,
                            color: deepForestGreen,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 8),

                // Items Ordered Description
                Text(
                  trx.items,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFF44403C),
                  ),
                ),
                if (trx.hasNotes) ...[
                  const SizedBox(height: 5),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.sticky_note_2_outlined,
                        size: 14,
                        color: warmTerracotta,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          'Catatan: ${trx.notes!.trim()}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFFB85316),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 11),

                // Bottom Row: Order Type badge, Payment Method badge, Cashier, Amount
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: trx.isTakeaway
                                  ? const Color(0xFFFFF1E6)
                                  : const Color(0xFFEBF3EE),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: trx.isTakeaway
                                    ? const Color(0xFFF5D0B5)
                                    : const Color(0xFFC6DFD1),
                              ),
                            ),
                            child: Text(
                              trx.orderTypeLabel,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: trx.isTakeaway
                                    ? const Color(0xFFB85316)
                                    : deepForestGreen,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: trx.paymentMethod == 'QRIS'
                                  ? warmTerracotta
                                  : warmCream,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: trx.paymentMethod == 'QRIS'
                                    ? warmTerracotta
                                    : warmBorder,
                              ),
                            ),
                            child: Text(
                              trx.paymentMethod,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: trx.paymentMethod == 'QRIS'
                                    ? Colors.white
                                    : deepForestGreen,
                              ),
                            ),
                          ),
                          Text(
                            trx.cashier,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              color: subTextGrey,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _formatCurrency(trx.totalAmount),
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: textDark,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),

                // Detail Terbuka (Accordion / Dropdown)
                if (isExpanded) ...[
                  const SizedBox(height: 14),
                  const Divider(
                    height: 1,
                    thickness: 1,
                    color: warmBorder,
                  ),
                  const SizedBox(height: 12),

                  // 1. RINCIAN PESANAN
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'RINCIAN PESANAN',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: deepForestGreen,
                          letterSpacing: 0.6,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2.5),
                        decoration: BoxDecoration(
                          color: trx.isTakeaway
                              ? const Color(0xFFFFF1E6)
                              : const Color(0xFFEBF3EE),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: trx.isTakeaway
                                ? const Color(0xFFF5D0B5)
                                : const Color(0xFFC6DFD1),
                          ),
                        ),
                        child: Text(
                          trx.orderTypeLabel,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: trx.isTakeaway
                                ? const Color(0xFFB85316)
                                : deepForestGreen,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ...trx.details.map((detail) => Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment:
                              MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '• ${detail.quantity}x ${detail.name}',
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: textDark,
                                    ),
                                  ),
                                  if (detail.sambal != null &&
                                      detail.sambal!.trim().isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(
                                          left: 10, top: 3),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 7, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFFFF1E6),
                                          borderRadius:
                                              BorderRadius.circular(5),
                                          border: Border.all(
                                              color: const Color(0xFFF5D0B5)),
                                        ),
                                        child: Text(
                                          '🌶️ ${detail.sambal}',
                                          style: const TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFFB85316),
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            Text(
                              _formatCurrency(detail.price * detail.quantity),
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: textDark,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                      )),
                  if (trx.hasNotes) ...[
                    const SizedBox(height: 4),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 7),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF8EE),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFF5D0B5)),
                      ),
                      child: Text(
                        'Catatan: ${trx.notes!.trim()}',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFFB85316),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),

                  // 2. RINCIAN PEMBAYARAN
                  const Text(
                    'RINCIAN PEMBAYARAN',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: deepForestGreen,
                      letterSpacing: 0.6,
                    ),
                  ),
                  const SizedBox(height: 6),
                  _buildDetailRow(
                    label: 'Subtotal',
                    value: _formatCurrency(trx.subtotal),
                  ),
                  if (trx.packagingFee > 0) ...[
                    const SizedBox(height: 4),
                    _buildDetailRow(
                      label: 'Biaya Bungkus',
                      value: _formatCurrency(trx.packagingFee),
                    ),
                  ],
                  if (trx.roundingAmount != 0) ...[
                    const SizedBox(height: 4),
                    _buildDetailRow(
                      label: 'Pembulatan',
                      value: _formatSignedCurrency(trx.roundingAmount),
                    ),
                  ],
                  const SizedBox(height: 6),
                  _buildDetailRow(
                    label: 'Total Akhir',
                    value: _formatCurrency(trx.totalAmount),
                    isBold: true,
                  ),
                  const SizedBox(height: 8),

                  // Breakdown Uang Tunai / Status QRIS
                  if (trx.paymentMethod.toUpperCase().contains('TUNAI')) ...[
                    _buildDetailRow(
                      label: 'Uang dari Pelanggan',
                      value: _formatCurrency(trx.cashReceived),
                    ),
                    const SizedBox(height: 5),
                    _buildDetailRow(
                      label: 'Uang Kembalian',
                      value: _formatCurrency(trx.change),
                      highlightValue: true,
                    ),
                  ] else ...[
                    _buildDetailRow(
                      label: 'Metode Pembayaran',
                      value: 'QRIS PrekDuaDara (Non-Tunai)',
                    ),
                    const SizedBox(height: 4),
                    _buildDetailRow(
                      label: 'Status Pembayaran',
                      value: 'LUNAS (NMID: ID10293847562)',
                    ),
                  ],

                  const SizedBox(height: 14),
                  const Divider(
                    height: 1,
                    thickness: 1,
                    color: warmBorder,
                  ),
                  const SizedBox(height: 12),

                  // 3. Tombol CETAK ULANG STRUK
                  SizedBox(
                    width: double.infinity,
                    height: 44,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: deepForestGreen, width: 1.2),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        backgroundColor: warmCream,
                        foregroundColor: deepForestGreen,
                      ),
                      onPressed: () => _handleReprintReceipt(trx),
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.print_rounded, size: 17, color: deepForestGreen),
                          SizedBox(width: 8),
                          Text(
                            'CETAK ULANG STRUK',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: deepForestGreen,
                              letterSpacing: 0.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  // --- Validasi Akhir Shift Section ---
  Widget _buildValidasiShiftSection() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cardWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: warmBorder, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'VALIDASI AKHIR SHIFT',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: deepForestGreen,
                  letterSpacing: 0.6,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: warmCream,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: warmBorder),
                ),
                child: Text(
                  'Kasir: $_namaKasir',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: deepForestGreen,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Tutup Shift Sekarang Button
          SizedBox(
            width: double.infinity,
            height: 50,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: deepForestGreen,
                foregroundColor: warmCream,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              onPressed: _handleCloseShift,
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.lock_outline_rounded, size: 18, color: warmCream),
                  SizedBox(width: 8),
                  Text(
                    'TUTUP SHIFT SEKARANG',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                      color: warmCream,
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
}
