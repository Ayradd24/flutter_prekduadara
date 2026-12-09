import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../database/app_database.dart';
import '../widget/app_drawer.dart';
import 'beranda.dart';
import '../services/api_service.dart';
import '../services/notification_service.dart';
import '../services/order_state_service.dart';
export '../services/order_state_service.dart' show MenuItemData;
import '../services/receipt_service.dart';
import '../services/secure_storage_service.dart';
import '../services/session_guard.dart';
import '../services/settings_service.dart';

// Palette warna konsisten identitas web PrekDuaDara (selaras dengan Beranda)
const Color warmCream = Color(0xFFF7F5EE);
const Color cardWhite = Color(0xFFFFFFFF);
const Color warmBorder = Color(0xFFEAE6DF);
const Color deepForestGreen = Color(0xFF153B2B);
const Color warmTerracotta = Color(0xFFD96B27);
const Color textDark = Color(0xFF1C1917);
const Color subTextGrey = Color(0xFF78716C);

/// Custom formatter pemisah ribuan (titik `.` setiap 3 digit dari kanan)
/// dengan penghapusan nol di depan dan penjagaan posisi kursor.
class RibuanInputFormatter extends TextInputFormatter {
  static String formatDigits(String raw) {
    final digitsOnly = raw.replaceAll(RegExp(r'[^0-9]'), '');
    final trimmed = digitsOnly.replaceFirst(RegExp(r'^0+'), '');
    if (trimmed.isEmpty) return '';
    return trimmed.replaceAllMapped(
      RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
      (Match m) => '${m[1]}.',
    );
  }

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final rawText = newValue.text;
    final selectionEnd = newValue.selection.end.clamp(0, rawText.length);

    final digitsAll = rawText.replaceAll(RegExp(r'[^0-9]'), '');
    final trimmedLength = digitsAll.replaceFirst(RegExp(r'^0+'), '').length;
    final leadingZeros = digitsAll.length - trimmedLength;

    final digitsBeforeCursorRaw = rawText
        .substring(0, selectionEnd)
        .replaceAll(RegExp(r'[^0-9]'), '')
        .length;
    final targetDigitIndex =
        (digitsBeforeCursorRaw - leadingZeros).clamp(0, trimmedLength);

    final formatted = formatDigits(rawText);
    if (formatted.isEmpty) {
      return const TextEditingValue(
        text: '',
        selection: TextSelection.collapsed(offset: 0),
      );
    }

    int cursorOffset = 0;
    int seenDigits = 0;
    while (cursorOffset < formatted.length && seenDigits < targetDigitIndex) {
      if (formatted[cursorOffset] != '.') {
        seenDigits++;
      }
      cursorOffset++;
    }

    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: cursorOffset),
    );
  }
}

const List<String> kSambalOptions = [
  'Sambal Bawang',
  'Sambal Matah',
  'Sambal Tomat',
  'Sambal Ijo',
];

class OrderItem {
  final MenuItemData menuItem;
  int quantity;
  List<String?> sambalPerPortion;

  /// Pilihan sambal dihilangkan hanya untuk kategori Minuman
  /// (tetap tersedia untuk Paket Menu & Tambahan).
  static bool isSambalEligibleCategory(String category) {
    final normalized = category.trim().toLowerCase();
    return normalized != 'minuman' && !normalized.contains('minuman');
  }

  bool get supportsSambal => isSambalEligibleCategory(menuItem.category);

  OrderItem({
    required this.menuItem,
    required this.quantity,
    List<String?>? sambalPerPortion,
    String? defaultSambal,
  }) : sambalPerPortion = isSambalEligibleCategory(menuItem.category)
            ? (sambalPerPortion ??
                List<String?>.generate(
                  quantity,
                  (_) => defaultSambal,
                ))
            : List<String?>.filled(quantity, null, growable: true);

  int get totalPrice => menuItem.price * quantity;

  void syncPortions({String? defaultSambal}) {
    final effectiveDefault = supportsSambal ? defaultSambal : null;
    if (sambalPerPortion.length < quantity) {
      sambalPerPortion.addAll(
        List<String?>.generate(
          quantity - sambalPerPortion.length,
          (_) => effectiveDefault,
        ),
      );
    } else if (sambalPerPortion.length > quantity) {
      sambalPerPortion = sambalPerPortion.sublist(0, quantity);
    }
    if (!supportsSambal) {
      for (int i = 0; i < sambalPerPortion.length; i++) {
        sambalPerPortion[i] = null;
      }
    }
  }
}

class TransaksiPage extends StatefulWidget {
  final Map<String, int>? initialItemCounts;
  final List<MenuItemData>? initialMenuItems;
  final String? currentKasir;
  final String? currentShift;
  final Future<bool> Function(String cashier, int? expectedPasskeyVersion)?
      checkSessionActive;
  final Future<int?> Function()? readPasskeyVersion;
  final Future<void> Function()? clearSession;
  final Duration sessionCheckInterval;
  final Future<StoreSettingsConfig> Function({bool forceRefresh})?
      fetchStoreSettings;
  final Future<OperationalSettingsStatus> Function({bool forceRefresh})?
      fetchOperationalStatus;
  final Future<Map<String, dynamic>> Function({
    required int total,
    required String paymentMethod,
    String? cashier,
    String orderType,
    int? subtotal,
    int packagingFee,
    int roundingAmount,
    String? notes,
    int? cashReceived,
    int? changeAmount,
    required List<Map<String, dynamic>> items,
  })? submitOrder;

  const TransaksiPage({
    super.key,
    this.initialItemCounts,
    this.initialMenuItems,
    this.currentKasir,
    this.currentShift,
    this.checkSessionActive,
    this.readPasskeyVersion,
    this.clearSession,
    this.sessionCheckInterval = const Duration(seconds: 5),
    this.fetchStoreSettings,
    this.fetchOperationalStatus,
    this.submitOrder,
  });

  @override
  State<TransaksiPage> createState() => _TransaksiPageState();
}

class _TransaksiPageState extends State<TransaksiPage>
    with WidgetsBindingObserver {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  String _orderType = 'dine_in'; // 'dine_in' atau 'takeaway'
  String _paymentMethod = 'Tunai';
  String _orderNotes = '';
  bool _isTransactionCompleted = false;
  bool _isPreparingPayment = false;
  bool _isSubmitting = false;
  StoreSettingsConfig _storeSettings = const StoreSettingsConfig();
  OperationalSettingsStatus _operationalStatus =
      const OperationalSettingsStatus();
  bool _isCheckingOperationalStatus = false;
  late List<MenuItemData> _allMenuItems;
  final Map<String, int> _initialCounts = {};
  Timer? _sessionTimer;
  Timer? _operationalTimer;
  bool _isAutoRedirecting = false;
  String? _resolvedKasir;

  bool get _isCashierLocked => _operationalStatus.isCashierLocked;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _resolvedKasir = (widget.currentKasir != null &&
            widget.currentKasir!.trim().isNotEmpty &&
            widget.currentKasir != 'Pilih Kasir')
        ? widget.currentKasir!.trim()
        : null;
    if (_resolvedKasir == null) {
      SettingsService.getLastKasir().then((saved) async {
        final fallback = (saved != null && saved.trim().isNotEmpty)
            ? saved.trim()
            : await SecureStorageService().getCurrentKasir();
        if (mounted &&
            fallback != null &&
            fallback.trim().isNotEmpty &&
            fallback != 'Pilih Kasir') {
          setState(() => _resolvedKasir = fallback.trim());
        }
      });
    }
    _orderType = OrderStateService.orderType;
    _orderNotes = OrderStateService.notes;
    if (widget.initialMenuItems != null && widget.initialMenuItems!.isNotEmpty) {
      _allMenuItems = List<MenuItemData>.from(widget.initialMenuItems!);
      OrderStateService.setMenuCatalog(_allMenuItems);
    } else {
      _allMenuItems = List<MenuItemData>.from(OrderStateService.menuCatalog);
    }

    if (widget.initialItemCounts != null && widget.initialItemCounts!.isNotEmpty) {
      _initialCounts.addAll(widget.initialItemCounts!);
    } else if (OrderStateService.hasActiveOrder) {
      _initialCounts.addAll(OrderStateService.itemCounts);
    }

    _syncOrderedItemsFromCatalog();
    _loadStoreSettings();
    _checkOperationalStatus(forceRefresh: true);
    _refreshMenuCatalog();
    _sessionTimer = Timer.periodic(widget.sessionCheckInterval, (_) {
      if (mounted) {
        _checkActiveSession();
      }
    });
    _operationalTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) {
        _checkOperationalStatus(forceRefresh: true);
        _loadStoreSettings(forceRefresh: true);
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sessionTimer?.cancel();
    _operationalTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      _checkActiveSession();
      _checkOperationalStatus(forceRefresh: true);
      _loadStoreSettings(forceRefresh: true);
    }
  }

  Future<void> _checkOperationalStatus({
    bool forceRefresh = true,
    bool showFeedback = false,
  }) async {
    if (!mounted) return;
    if (showFeedback) {
      setState(() => _isCheckingOperationalStatus = true);
    }
    try {
      final status = await (widget.fetchOperationalStatus?.call(
            forceRefresh: forceRefresh,
          ) ??
          ApiService.ambilStatusOperasional(
            forceRefresh: forceRefresh,
          ));
      if (!mounted) return;
      setState(() {
        _operationalStatus = status;
        _isCheckingOperationalStatus = false;
      });
      if (showFeedback) {
        final locked = status.isCashierLocked;
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              locked
                  ? 'Kasir masih terkunci — ${status.reopenInfoText()}'
                  : 'Toko buka — transaksi dapat dilanjutkan.',
            ),
            backgroundColor: locked ? const Color(0xFFB91C1C) : deepForestGreen,
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      debugPrint('⚠️ Gagal mengecek status operasional di Transaksi: $e');
      if (mounted) {
        setState(() => _isCheckingOperationalStatus = false);
      }
    }
  }

  Future<void> _checkActiveSession() async {
    final cashierName = _resolvedKasir;
    if (_isAutoRedirecting ||
        !mounted ||
        cashierName == null ||
        cashierName.isEmpty) {
      return;
    }

    await SessionGuard.checkAndForceLogoutIfInvalid(
      context: context,
      cashierName: cashierName,
      checkSessionActive: widget.checkSessionActive,
      readPasskeyVersion: widget.readPasskeyVersion,
      clearSession: widget.clearSession,
      beforeRedirect: () {
        _isAutoRedirecting = true;
        _sessionTimer?.cancel();
        _operationalTimer?.cancel();
      },
    );
  }

  void _syncOrderedItemsFromCatalog() {
    _initialCounts.forEach((rawKey, count) {
      if (count <= 0) return;

      final matchedItem = OrderStateService.findMenuItem(rawKey, _allMenuItems);
      if (matchedItem == null) return;

      final canonicalKey = OrderStateService.cartKeyForItem(matchedItem);
      OrderStateService.setItemCount(canonicalKey, count);

      final supportsSambal =
          OrderItem.isSambalEligibleCategory(matchedItem.category);
      const String? defaultSambal = null;

      final existingIndex = _orderedItems.indexWhere(
        (order) =>
            OrderStateService.cartKeyForItem(order.menuItem) == canonicalKey,
      );

      if (existingIndex >= 0) {
        final existing = _orderedItems[existingIndex];
        final updated = OrderItem(
          menuItem: matchedItem,
          quantity: existing.quantity,
          sambalPerPortion: supportsSambal ? existing.sambalPerPortion : null,
          defaultSambal: defaultSambal,
        );
        updated.syncPortions(defaultSambal: defaultSambal);
        _orderedItems[existingIndex] = updated;
      } else {
        final savedSambal = supportsSambal
            ? (OrderStateService.getSambalChoices(canonicalKey) ??
                OrderStateService.getSambalChoices(rawKey) ??
                OrderStateService.getSambalChoices(matchedItem.title))
            : null;
        final orderItem = OrderItem(
          menuItem: matchedItem,
          quantity: count,
          sambalPerPortion: savedSambal,
          defaultSambal: defaultSambal,
        );
        orderItem.syncPortions(defaultSambal: defaultSambal);
        _orderedItems.add(orderItem);
        OrderStateService.setSambalChoices(
          canonicalKey,
          orderItem.sambalPerPortion,
        );
      }
    });
  }

  Future<void> _refreshMenuCatalog() async {
    final latestCatalog = await OrderStateService.syncMenuCatalogFromApi();
    if (latestCatalog != null) {
      if (!mounted) return;
      setState(() {
        _allMenuItems = latestCatalog;
        _syncOrderedItemsFromCatalog();
      });
      return;
    }

    if (_allMenuItems.isEmpty) {
      try {
        final cached = await AppDatabase.instance.getCachedMenuItems();
        if (mounted && cached.isNotEmpty) {
          OrderStateService.setMenuCatalog(cached);
          setState(() {
            _allMenuItems = cached;
            _syncOrderedItemsFromCatalog();
          });
        }
      } catch (e) {
        debugPrint('Gagal membaca cache menu lokal di Transaksi: $e');
      }
    }
  }

  // List of active ordered items (dimulai dari 0)
  final List<OrderItem> _orderedItems = [];

  // Helper formatting for Indonesian Rupiah (mendukung angka negatif)
  String _formatCurrency(int amount) {
    final isNeg = amount < 0;
    String str = amount.abs().toString();
    String result = '';
    int count = 0;
    for (int i = str.length - 1; i >= 0; i--) {
      result = str[i] + result;
      count++;
      if (count == 3 && i > 0) {
        result = '.$result';
        count = 0;
      }
    }
    return isNeg ? '-Rp $result' : 'Rp $result';
  }

  String _formatSignedCurrency(int amount) {
    if (amount > 0) return '+${_formatCurrency(amount)}';
    return _formatCurrency(amount);
  }

  Future<void> _loadStoreSettings({bool forceRefresh = true}) async {
    final cfg = await (widget.fetchStoreSettings?.call(
          forceRefresh: forceRefresh,
        ) ??
        ApiService.ambilPengaturanToko(forceRefresh: forceRefresh));
    if (mounted) {
      setState(() {
        _storeSettings = cfg;
        if (!_storeSettings.isPaymentMethodEnabled(_paymentMethod)) {
          _paymentMethod = _storeSettings.preferredPaymentMethod;
        }
      });
    }
  }

  int get _totalPortions {
    int count = 0;
    for (var item in _orderedItems) {
      count += item.quantity;
    }
    return count;
  }

  int get _subtotal {
    int total = 0;
    for (var item in _orderedItems) {
      total += item.totalPrice;
    }
    return total;
  }

  int get _packagingFee =>
      _orderType == 'takeaway'
          ? _totalPortions * _storeSettings.packagingFeePerPortion
          : 0;

  int get _roundingAmount => _storeSettings.calculateCashRounding(
        _subtotal + _packagingFee,
        isCash: _paymentMethod.toUpperCase().contains('TUNAI'),
      );

  int get _grandTotal => _subtotal + _packagingFee + _roundingAmount;


  void _showSambalPicker(OrderItem order, {int portionIndex = 0}) {
    if (!order.supportsSambal) return;
    order.syncPortions();
    final bool isMultiPortion = order.quantity > 1;
    final currentSambal = (portionIndex < order.sambalPerPortion.length)
        ? order.sambalPerPortion[portionIndex]
        : null;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: const Color(0xFFD6D3CD),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                const Row(
                  children: [
                    Icon(Icons.local_fire_department_rounded,
                        color: warmTerracotta, size: 22),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Pilih Varian Sambal',
                        style: TextStyle(
                          fontFamily: 'serif',
                          fontFamilyFallback: ['Georgia', 'Times New Roman', 'serif'],
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: deepForestGreen,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Menu: ${order.menuItem.title}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: subTextGrey,
                  ),
                ),
                const SizedBox(height: 14),
                ...kSambalOptions.map((sambal) {
                  final isSelected = currentSambal == sambal;
                  return InkWell(
                    onTap: () {
                      setState(() {
                        if (portionIndex < order.sambalPerPortion.length) {
                          order.sambalPerPortion[portionIndex] = sambal;
                        }
                      });
                      OrderStateService.setSambalChoices(
                        OrderStateService.cartKeyForItem(order.menuItem),
                        order.sambalPerPortion,
                      );
                      Navigator.pop(ctx);
                    },
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: isSelected ? const Color(0xFFFFF1E6) : warmCream,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isSelected ? warmTerracotta : warmBorder,
                          width: isSelected ? 1.4 : 1,
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Row(
                              children: [
                                const Text('🌶️', style: TextStyle(fontSize: 16)),
                                const SizedBox(width: 10),
                                Flexible(
                                  child: Text(
                                    sambal,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                                      color: isSelected ? const Color(0xFFB85316) : textDark,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (isSelected)
                            const Icon(Icons.check_circle_rounded, color: warmTerracotta, size: 20),
                        ],
                      ),
                    ),
                  );
                }),
                InkWell(
                  onTap: () {
                    setState(() {
                      if (portionIndex < order.sambalPerPortion.length) {
                        order.sambalPerPortion[portionIndex] = null;
                      }
                    });
                    OrderStateService.setSambalChoices(
                      OrderStateService.cartKeyForItem(order.menuItem),
                      order.sambalPerPortion,
                    );
                    Navigator.pop(ctx);
                  },
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(
                      color: currentSambal == null ? warmCream : Colors.transparent,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: warmBorder,
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Tanpa Sambal',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: subTextGrey,
                          ),
                        ),
                        if (currentSambal == null)
                          const Icon(Icons.check_rounded, color: deepForestGreen, size: 20),
                      ],
                    ),
                  ),
                ),
                if (isMultiPortion) ...[
                  const SizedBox(height: 10),
                  Center(
                    child: TextButton.icon(
                      onPressed: () {
                        setState(() {
                          for (int k = 0; k < order.sambalPerPortion.length; k++) {
                            order.sambalPerPortion[k] = currentSambal;
                          }
                        });
                        OrderStateService.setSambalChoices(
                          OrderStateService.cartKeyForItem(order.menuItem),
                          order.sambalPerPortion,
                        );
                        Navigator.pop(ctx);
                      },
                      icon: const Icon(Icons.copy_all_rounded, size: 16, color: deepForestGreen),
                      label: const Text(
                        'Samakan sambal ke semua item ini',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: deepForestGreen,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _submitTransactionAndShowSuccess({
    int? bayar,
    int? kembalian,
    String? catatan,
    VoidCallback? onBeforeShowSuccess,
  }) async {
    if (_isSubmitting) return;
    setState(() {
      _isSubmitting = true;
    });

    try {
      // Ambil kasir yang sedang bertugas dari widget/settings
      final savedKasir = await SettingsService.getLastKasir();
      final kasirName = (widget.currentKasir != null &&
              widget.currentKasir!.trim().isNotEmpty &&
              widget.currentKasir != 'Pilih Kasir')
          ? widget.currentKasir!
          : ((savedKasir != null && savedKasir.trim().isNotEmpty)
              ? savedKasir
              : 'Kasir');

      // Siapkan rincian item pesanan untuk database MariaDB (mendukung sambal berbeda per porsi)
      final List<Map<String, dynamic>> itemsPayload = [];
      for (var item in _orderedItems) {
        item.syncPortions();
        final Map<String?, int> sambalCounts = {};
        for (var s in item.sambalPerPortion) {
          final effectiveSambal = item.supportsSambal ? s : null;
          sambalCounts[effectiveSambal] =
              (sambalCounts[effectiveSambal] ?? 0) + 1;
        }

        sambalCounts.forEach((sambalOpt, qty) {
          final map = <String, dynamic>{
            'productId': int.tryParse(item.menuItem.id),
            'name': item.menuItem.title,
            'category': item.menuItem.category,
            'price': item.menuItem.price,
            'quantity': qty,
            'subtotal': item.menuItem.price * qty,
            'image': item.menuItem.imageUrl,
          };
          if (item.supportsSambal &&
              sambalOpt != null &&
              sambalOpt.trim().isNotEmpty) {
            map['sambal'] = sambalOpt.trim();
          }
          itemsPayload.add(map);
        });
      }

      final bool isQris = _paymentMethod.toUpperCase().contains('QRIS');
      final String orderTypeSnapshot = _orderType;
      final int subtotalSnapshot = _subtotal;
      final int packagingFeeSnapshot = _packagingFee;
      final int roundingAmountSnapshot = _roundingAmount;
      final int grandTotalSnapshot = _grandTotal;
      final String? notesSnapshot =
          (catatan != null && catatan.trim().isNotEmpty)
              ? catatan.trim()
              : (_orderNotes.trim().isNotEmpty ? _orderNotes.trim() : null);

      final int cashReceivedVal =
          isQris ? grandTotalSnapshot : (bayar ?? grandTotalSnapshot);
      final int changeAmountVal = isQris
          ? 0
          : (kembalian ??
              (cashReceivedVal > grandTotalSnapshot
                  ? cashReceivedVal - grandTotalSnapshot
                  : 0));

      final List<ReceiptLineItem> receiptItemsSnapshot = itemsPayload
          .map(
            (item) => ReceiptLineItem(
              name: item['name']?.toString() ?? 'Menu',
              quantity: int.tryParse(item['quantity']?.toString() ?? '1') ?? 1,
              price: int.tryParse(item['price']?.toString() ?? '0') ?? 0,
              sambal: item['sambal']?.toString(),
            ),
          )
          .toList();

      // Kirim pesanan ke backend MariaDB
      final submitFn = widget.submitOrder ?? ApiService.kirimPesanan;
      final apiResult = await submitFn(
        total: grandTotalSnapshot,
        paymentMethod: _paymentMethod,
        cashier: kasirName,
        orderType: orderTypeSnapshot,
        subtotal: subtotalSnapshot,
        packagingFee: packagingFeeSnapshot,
        roundingAmount: roundingAmountSnapshot,
        notes: notesSnapshot,
        cashReceived: cashReceivedVal,
        changeAmount: changeAmountVal,
        items: itemsPayload,
      );

      final dynamic savedData = apiResult['data'];
      final String rawTrxId =
          (savedData is Map ? savedData['id']?.toString() : null) ??
          'TRX-${DateTime.now().millisecondsSinceEpoch.toString().substring(7)}';
      final String receiptNumber =
          rawTrxId.startsWith('#') ? rawTrxId : '#$rawTrxId';

      final now = DateTime.now();
      final String timeStr =
          '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
      final String dateStr = '${now.day}/${now.month}/${now.year}';

      final receiptData = ReceiptData(
        receiptId: receiptNumber,
        time: timeStr,
        date: dateStr,
        cashier: kasirName,
        orderType: orderTypeSnapshot,
        paymentMethod: _paymentMethod,
        items: receiptItemsSnapshot,
        subtotal: subtotalSnapshot,
        packagingFee: packagingFeeSnapshot,
        roundingAmount: roundingAmountSnapshot,
        totalAmount: grandTotalSnapshot,
        cashReceived: cashReceivedVal,
        changeAmount: changeAmountVal,
        notes: notesSnapshot,
        storeName: _storeSettings.namaWarung,
        storeAddress: _storeSettings.alamat,
        storeFooter: _storeSettings.pesanFooter,
      );

      // Bangun & cetak payload ESC/POS thermal receipt
      final escPosBytes = ReceiptService.buildEscPosBytes(receiptData);
      debugPrint(
        '🖨️ Auto-print ESC/POS (${escPosBytes.length} bytes):\n${ReceiptService.buildThermalReceiptText(receiptData)}',
      );

      if (apiResult['success'] == true) {
        await NotificationService.showPaymentSuccessNotification(
          receiptNumber: receiptNumber,
          paymentMethod: _paymentMethod,
          totalAmount: grandTotalSnapshot,
          cashReceived: cashReceivedVal,
          changeAmount: changeAmountVal,
        );
      }

      if (!mounted) return;
      setState(() {
        _isTransactionCompleted = true;
      });
      onBeforeShowSuccess?.call();

      final String orderTypeDisplay =
          orderTypeSnapshot == 'takeaway' ? 'Takeaway' : 'Dine-In';
      final List<String> summaryLines = [
        'Tipe Pesanan: $orderTypeDisplay',
        'Metode Pembayaran: $_paymentMethod',
        'Subtotal: ${_formatCurrency(subtotalSnapshot)}',
        if (packagingFeeSnapshot > 0)
          'Biaya Bungkus: ${_formatCurrency(packagingFeeSnapshot)}',
        if (roundingAmountSnapshot != 0)
          'Pembulatan: ${_formatSignedCurrency(roundingAmountSnapshot)}',
        'Total Akhir: ${_formatCurrency(grandTotalSnapshot)}',
        if (!isQris) ...[
          'Bayar: ${_formatCurrency(cashReceivedVal)}',
          'Kembalian: ${_formatCurrency(changeAmountVal)}',
        ],
        if (notesSnapshot != null) 'Catatan: $notesSnapshot',
        '',
        'Struk dicetak ke Thermal ESC/POS Printer',
      ];

      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          backgroundColor: cardWhite,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: warmBorder, width: 1),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.check_circle_rounded,
                    color: deepForestGreen, size: 54),
                const SizedBox(height: 12),
                const Text(
                  'Pesanan Berhasil Disimpan!',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: 'serif',
                    fontFamilyFallback: ['Georgia', 'Times New Roman', 'serif'],
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: deepForestGreen,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  summaryLines.join('\n'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 13,
                    color: subTextGrey,
                    height: 1.45,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                if (apiResult['success'] != true) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEE2E2),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFFCA5A5)),
                    ),
                    child: Text(
                      '⚠ ${apiResult['message'] ?? 'Koneksi ke server gagal'}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFFDC2626),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: deepForestGreen, width: 1.3),
                    foregroundColor: deepForestGreen,
                    minimumSize: const Size(double.infinity, 44),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: () {
                    ReceiptService.showReceiptPreviewDialog(
                      context: context,
                      data: receiptData,
                      primaryGreen: deepForestGreen,
                    );
                  },
                  icon: const Icon(Icons.receipt_long_rounded, size: 18),
                  label: const Text(
                    'Preview & Cetak Struk',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(height: 8),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: deepForestGreen,
                    foregroundColor: warmCream,
                    elevation: 0,
                    minimumSize: const Size(double.infinity, 44),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () {
                    Navigator.pop(ctx);
                    OrderStateService.clearOrder();
                    setState(() {
                      _orderedItems.clear();
                      _orderType = 'dine_in';
                      _orderNotes = '';
                    });
                    if (Navigator.canPop(context)) {
                      Navigator.pop(context, true);
                    } else {
                      Navigator.pushReplacement(
                        context,
                        MaterialPageRoute(
                          builder: (context) => BerandaPage(
                            currentKasir: widget.currentKasir,
                            currentShift: widget.currentShift,
                          ),
                        ),
                      );
                    }
                  },
                  child: const Text(
                    'Selesai & Transaksi Baru',
                    style: TextStyle(
                      color: warmCream,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }

  void _showCashPaymentDialog() {
    final bayarController = TextEditingController();
    final kembalianController = TextEditingController();
    final cttController = TextEditingController(text: _orderNotes);
    bool isDialogSubmitting = false;

    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            void updateKembalian(String value) {
              final clean = value.replaceAll(RegExp(r'[^0-9]'), '');
              if (clean.isEmpty) {
                kembalianController.text = '';
                return;
              }
              final nominal = int.tryParse(clean) ?? 0;
              final diff = nominal - _grandTotal;
              if (diff >= 0) {
                kembalianController.text = _formatCurrency(diff);
              } else {
                kembalianController.text = 'Kurang ${_formatCurrency(diff.abs())}';
              }
            }

            return PopScope(
              canPop: !isDialogSubmitting,
              child: Dialog(
                backgroundColor: cardWhite,
                insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(22),
                  side: const BorderSide(color: warmBorder, width: 1.2),
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(22, 24, 22, 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Judul Dialog
                      const Text(
                        'Silahkan Masukan Nominal',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontFamily: 'serif',
                          fontFamilyFallback: ['Georgia', 'Times New Roman', 'serif'],
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: deepForestGreen,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                        decoration: BoxDecoration(
                          color: warmCream,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: warmBorder),
                        ),
                        child: Text(
                          'Total Tagihan: ${_formatCurrency(_grandTotal)}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: deepForestGreen,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),

                      // Input 1: bayar
                      TextField(
                        controller: bayarController,
                        enabled: !isDialogSubmitting,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          RibuanInputFormatter(),
                        ],
                        autofocus: true,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: textDark,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                        onChanged: (val) {
                          setDialogState(() {
                            updateKembalian(val);
                          });
                        },
                        decoration: InputDecoration(
                          hintText: 'bayar',
                          hintStyle: const TextStyle(
                            color: Color(0xFFA8A29E),
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 15,
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(
                              color: warmBorder,
                              width: 1.4,
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(
                              color: deepForestGreen,
                              width: 1.8,
                            ),
                          ),
                          filled: true,
                          fillColor: cardWhite,
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Input 2: kembalian
                      TextField(
                        controller: kembalianController,
                        readOnly: true,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: deepForestGreen,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                        decoration: InputDecoration(
                          hintText: 'kembalian',
                          hintStyle: const TextStyle(
                            color: Color(0xFFA8A29E),
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 15,
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(
                              color: warmBorder,
                              width: 1.2,
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(
                              color: warmBorder,
                              width: 1.2,
                            ),
                          ),
                          filled: true,
                          fillColor: warmCream,
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Input 3: Catatan pesanan (keyboard teks standar)
                      TextField(
                        controller: cttController,
                        enabled: !isDialogSubmitting,
                        keyboardType: TextInputType.text,
                        textInputAction: TextInputAction.done,
                        textCapitalization: TextCapitalization.sentences,
                        onChanged: (val) {
                          _orderNotes = val;
                          OrderStateService.setNotes(val);
                        },
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: textDark,
                        ),
                        decoration: InputDecoration(
                          hintText: 'Catatan pesanan (opsional)',
                          hintStyle: const TextStyle(
                            color: Color(0xFFA8A29E),
                            fontSize: 14.5,
                            fontWeight: FontWeight.w500,
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 15,
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(
                              color: warmBorder,
                              width: 1.4,
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(
                              color: deepForestGreen,
                              width: 1.8,
                            ),
                          ),
                          filled: true,
                          fillColor: cardWhite,
                        ),
                      ),
                      const SizedBox(height: 22),

                      // Tombol DONE (dilengkapi loading guard anti double-tap)
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: deepForestGreen,
                            foregroundColor: warmCream,
                            disabledBackgroundColor:
                                deepForestGreen.withValues(alpha: 0.65),
                            disabledForegroundColor: warmCream,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: (isDialogSubmitting || _isSubmitting)
                              ? null
                              : () async {
                                  final clean = bayarController.text
                                      .replaceAll(RegExp(r'[^0-9]'), '');
                                  final bayarVal = int.tryParse(clean) ?? 0;

                                  if (bayarVal < _grandTotal) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          bayarVal == 0
                                              ? 'Silakan masukkan uang bayar pembeli!'
                                              : 'Uang bayar kurang dari total ${_formatCurrency(_grandTotal)}',
                                        ),
                                        duration: const Duration(seconds: 2),
                                        backgroundColor: const Color(0xFFDC2626),
                                        behavior: SnackBarBehavior.floating,
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(10),
                                        ),
                                      ),
                                    );
                                    return;
                                  }

                                  final cleanedNotes = cttController.text.trim();
                                  _orderNotes = cleanedNotes;
                                  OrderStateService.setNotes(cleanedNotes);

                                  setDialogState(() {
                                    isDialogSubmitting = true;
                                  });

                                  await _submitTransactionAndShowSuccess(
                                    bayar: bayarVal,
                                    kembalian: bayarVal - _grandTotal,
                                    catatan: cleanedNotes,
                                    onBeforeShowSuccess: () {
                                      if (ctx.mounted) {
                                        Navigator.pop(ctx);
                                      }
                                    },
                                  );

                                  if (ctx.mounted && isDialogSubmitting) {
                                    setDialogState(() {
                                      isDialogSubmitting = false;
                                    });
                                  }
                                },
                          child: isDialogSubmitting
                              ? const Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    SizedBox(
                                      width: 17,
                                      height: 17,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.2,
                                        color: warmCream,
                                      ),
                                    ),
                                    SizedBox(width: 10),
                                    Text(
                                      'MENYIMPAN...',
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 0.6,
                                        color: warmCream,
                                      ),
                                    ),
                                  ],
                                )
                              : const Text(
                                  'DONE',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.8,
                                    color: warmCream,
                                  ),
                                ),
                        ),
                      ),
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

  void _showQRISDialog() {
    final cttController = TextEditingController(text: _orderNotes);
    bool isDialogSubmitting = false;

    showDialog(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      builder: (ctx) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => PopScope(
          canPop: !isDialogSubmitting,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
            child: Dialog(
              insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(22),
                side: const BorderSide(color: warmBorder, width: 1),
              ),
              backgroundColor: cardWhite,
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Header
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Expanded(
                          child: Row(
                            children: [
                              Icon(Icons.qr_code_2_rounded, color: deepForestGreen, size: 22),
                              SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  'Pembayaran QRIS',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontFamily: 'serif',
                                    fontFamilyFallback: ['Georgia', 'Times New Roman', 'serif'],
                                    fontSize: 19,
                                    fontWeight: FontWeight.w700,
                                    color: deepForestGreen,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, size: 20, color: subTextGrey),
                          onPressed: isDialogSubmitting ? null : () => Navigator.pop(ctx),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Total Tagihan
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
                      decoration: BoxDecoration(
                        color: warmCream,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: warmBorder),
                      ),
                      child: Column(
                        children: [
                          const Text(
                            'TOTAL PEMBAYARAN',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: subTextGrey,
                              letterSpacing: 0.6,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _grandTotal > 0 ? _formatCurrency(_grandTotal) : 'Rp 0',
                            style: const TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w800,
                              color: deepForestGreen,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // QR Code Container
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: cardWhite,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: warmBorder),
                      ),
                      child: Column(
                        children: [
                          Container(
                            width: 175,
                            height: 175,
                            decoration: BoxDecoration(
                              color: warmCream,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                const Icon(
                                  Icons.qr_code_2_rounded,
                                  size: 155,
                                  color: textDark,
                                ),
                                Container(
                                  padding: const EdgeInsets.all(6),
                                  decoration: BoxDecoration(
                                    color: cardWhite,
                                    shape: BoxShape.circle,
                                    border: Border.all(color: deepForestGreen, width: 2),
                                  ),
                                  child: const Icon(
                                    Icons.restaurant_rounded,
                                    size: 18,
                                    color: deepForestGreen,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 10),
                          const Text(
                            'NMID: ID1029384756201\nPREK DUA DARA KASIR',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: subTextGrey,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    const Text(
                      'Tunggu pelanggan scan dan menyelesaikan pembayaran QRIS',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: subTextGrey,
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Input Catatan Pesanan (opsional) untuk QRIS
                    TextField(
                      controller: cttController,
                      enabled: !isDialogSubmitting,
                      keyboardType: TextInputType.text,
                      textInputAction: TextInputAction.done,
                      textCapitalization: TextCapitalization.sentences,
                      onChanged: (val) {
                        _orderNotes = val;
                        OrderStateService.setNotes(val);
                      },
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: textDark,
                      ),
                      decoration: InputDecoration(
                        hintText: 'Catatan pesanan (opsional)',
                        hintStyle: const TextStyle(
                          color: Color(0xFFA8A29E),
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(
                            color: warmBorder,
                            width: 1.3,
                          ),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(
                            color: deepForestGreen,
                            width: 1.8,
                          ),
                        ),
                        filled: true,
                        fillColor: warmCream,
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Action Button: Sudah Bayar & Cetak Struk (loading guard anti double-tap)
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: deepForestGreen,
                          foregroundColor: warmCream,
                          disabledBackgroundColor:
                              deepForestGreen.withValues(alpha: 0.65),
                          disabledForegroundColor: warmCream,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onPressed: (isDialogSubmitting || _isSubmitting)
                            ? null
                            : () async {
                                final cleanedNotes = cttController.text.trim();
                                _orderNotes = cleanedNotes;
                                OrderStateService.setNotes(cleanedNotes);

                                setDialogState(() {
                                  isDialogSubmitting = true;
                                });

                                await _submitTransactionAndShowSuccess(
                                  bayar: _grandTotal,
                                  kembalian: 0,
                                  catatan: cleanedNotes,
                                  onBeforeShowSuccess: () {
                                    if (ctx.mounted) {
                                      Navigator.pop(ctx);
                                    }
                                  },
                                );

                                if (ctx.mounted && isDialogSubmitting) {
                                  setDialogState(() {
                                    isDialogSubmitting = false;
                                  });
                                }
                              },
                        child: isDialogSubmitting
                            ? const Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  SizedBox(
                                    width: 17,
                                    height: 17,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.2,
                                      color: warmCream,
                                    ),
                                  ),
                                  SizedBox(width: 10),
                                  Text(
                                    'MENYIMPAN...',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.5,
                                      color: warmCream,
                                    ),
                                  ),
                                ],
                              )
                            : const FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(Icons.check_circle_outline_rounded, size: 18),
                                    SizedBox(width: 6),
                                    Text(
                                      'SUDAH BAYAR & CETAK STRUK',
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 0.4,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _handlePrintAndSave() async {
    if (_isPreparingPayment || _isSubmitting || _isCashierLocked) return;
    if (_orderedItems.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Pilih minimal 1 menu untuk pesanan'),
          duration: Duration(seconds: 1),
        ),
      );
      return;
    }

    setState(() => _isPreparingPayment = true);
    try {
      final selectedBeforeRefresh = _paymentMethod;
      // Evaluasi ulang status operasional & channel pembayaran sebelum membuka pembayaran
      await Future.wait([
        _checkOperationalStatus(forceRefresh: true),
        _loadStoreSettings(forceRefresh: true),
      ]);
      if (!mounted) return;
      if (_isCashierLocked) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Kasir terkunci — Toko tutup (${_operationalStatus.reopenInfoText()}).',
            ),
            backgroundColor: const Color(0xFFB91C1C),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 3),
          ),
        );
        return;
      }

      if (!_storeSettings.isPaymentMethodEnabled(selectedBeforeRefresh)) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Metode $selectedBeforeRefresh sedang dinonaktifkan. Beralih ke ${_storeSettings.preferredPaymentMethod}.',
            ),
            backgroundColor: warmTerracotta,
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 3),
          ),
        );
        return;
      }

      if (_paymentMethod == 'QRIS') {
        _showQRISDialog();
      } else {
        _showCashPaymentDialog();
      }
    } finally {
      if (mounted) {
        setState(() => _isPreparingPayment = false);
      }
    }
  }

  Widget _buildSambalPickerRow(OrderItem order, {required int portionIndex}) {
    final currentSambal = (portionIndex < order.sambalPerPortion.length)
        ? order.sambalPerPortion[portionIndex]
        : null;
    final hasSelection = currentSambal != null;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Sambal: ',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: Color(0xFF44403C),
            ),
          ),
          Flexible(
            child: InkWell(
              onTap: () => _showSambalPicker(order, portionIndex: portionIndex),
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: hasSelection ? const Color(0xFFFFF1E6) : warmCream,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: hasSelection ? const Color(0xFFF5D0B5) : warmBorder,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        hasSelection ? '🌶️ $currentSambal' : '+ Pilih Sambal',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: hasSelection
                              ? const Color(0xFFB85316)
                              : subTextGrey,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.arrow_drop_down_rounded,
                      size: 14,
                      color: hasSelection ? warmTerracotta : subTextGrey,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        statusBarBrightness: Brightness.light,
      ),
      child: PopScope<bool>(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) return;
          _handleBackToBeranda();
        },
        child: Scaffold(
          key: _scaffoldKey,
          backgroundColor: warmCream,
          appBar: _buildAppBar(),
          endDrawer: AppDrawer(
            currentPage: 'transaksi',
            currentKasir: widget.currentKasir,
            currentShift: widget.currentShift,
          ),
          body: SafeArea(
            top: false,
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Badge Pesanan Baru
                  _buildSubHeaderRow(),
                  const SizedBox(height: 14),

                        // Peringatan jika kasir terkunci karena toko tutup
                        if (_isCashierLocked) ...[
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEF2F2),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: const Color(0xFFFCA5A5),
                                width: 1.2,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Row(
                                  children: [
                                    Icon(
                                      Icons.lock_clock_rounded,
                                      size: 18,
                                      color: Color(0xFFB91C1C),
                                    ),
                                    SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Kasir Terkunci — Toko Tutup',
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFF991B1B),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${_operationalStatus.reopenInfoText()} • Transaksi baru dinonaktifkan sementara.',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF7F1D1D),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                SizedBox(
                                  height: 36,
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
                                      elevation: 0,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                    ),
                                    icon: _isCheckingOperationalStatus
                                        ? const SizedBox(
                                            width: 12,
                                            height: 12,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: warmCream,
                                            ),
                                          )
                                        : const Icon(
                                            Icons.refresh_rounded,
                                            size: 15,
                                          ),
                                    label: const Text(
                                      'Cek Status Ulang',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                        ],

                        // Pesanan Card
                        _buildPesananCard(),
                        const SizedBox(height: 14),

                        // Order Type Selector (Dine-In / Takeaway)
                        _buildOrderTypeSelector(),
                        const SizedBox(height: 14),

                        // Payment Method Selector
                        _buildPaymentMethodSelector(),
                        const SizedBox(height: 14),

                        // Subtotal & Summary Card
                        _buildSummaryCard(),
                        const SizedBox(height: 16),

                        // Print and Save Button
                        _buildPrintButton(),
                        const SizedBox(height: 12),

                        // Printer Ready Status
                        _buildPrinterStatus(),
                        const SizedBox(height: 20),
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
      Navigator.pop(context, _isTransactionCompleted);
    } else {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (context) => BerandaPage(
            currentKasir: widget.currentKasir,
            currentShift: widget.currentShift,
          ),
        ),
      );
    }
  }

  // --- Header ---
  PreferredSizeWidget _buildAppBar() {
    return AppBar(
      backgroundColor: cardWhite,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleSpacing: 0,
      leading: IconButton(
        tooltip: 'Kembali ke Beranda',
        icon: const Icon(Icons.arrow_back_rounded, color: deepForestGreen),
        onPressed: _handleBackToBeranda,
      ),
      title: const Text(
        'Transaksi',
        style: TextStyle(
          fontFamily: 'serif',
          fontFamilyFallback: ['Georgia', 'Times New Roman', 'serif'],
          fontSize: 23,
          fontWeight: FontWeight.w700,
          color: deepForestGreen,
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
        child: Divider(height: 1, thickness: 1, color: warmBorder),
      ),
    );
  }

  // --- Sub Header: Badge Pesanan Baru ---
  Widget _buildSubHeaderRow() {
    return Row(
      children: [
        // PESANAN BARU Badge
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: cardWhite,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: warmBorder, width: 1),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.circle, color: warmTerracotta, size: 7),
              SizedBox(width: 6),
              Text(
                'PESANAN BARU',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: deepForestGreen,
                  letterSpacing: 0.6,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // --- Order Type Selector Card (Dine-In / Takeaway) ---
  Widget _buildOrderTypeSelector() {
    final bool isTakeaway = _orderType == 'takeaway';
    final int feePerPortion = _storeSettings.packagingFeePerPortion;

    return Container(
      decoration: BoxDecoration(
        color: cardWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: warmBorder, width: 1),
      ),
      padding: const EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'TIPE PESANAN',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: deepForestGreen,
                  letterSpacing: 0.6,
                ),
              ),
              if (feePerPortion > 0) ...[
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'Bungkus +${_formatCurrency(feePerPortion)}/porsi',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: subTextGrey,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 11),
          Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: () {
                    setState(() {
                      _orderType = 'dine_in';
                    });
                    OrderStateService.setOrderType('dine_in');
                  },
                  borderRadius: BorderRadius.circular(12),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
                    decoration: BoxDecoration(
                      color: !isTakeaway ? deepForestGreen : warmCream,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: !isTakeaway ? deepForestGreen : warmBorder,
                        width: 1.2,
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.restaurant_rounded,
                          size: 18,
                          color: !isTakeaway ? warmCream : const Color(0xFF44403C),
                        ),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(
                            'Dine-In',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: !isTakeaway ? warmCream : const Color(0xFF44403C),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: InkWell(
                  onTap: () {
                    setState(() {
                      _orderType = 'takeaway';
                    });
                    OrderStateService.setOrderType('takeaway');
                  },
                  borderRadius: BorderRadius.circular(12),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
                    decoration: BoxDecoration(
                      color: isTakeaway ? deepForestGreen : warmCream,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isTakeaway ? deepForestGreen : warmBorder,
                        width: 1.2,
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.takeout_dining_rounded,
                          size: 18,
                          color: isTakeaway ? warmCream : const Color(0xFF44403C),
                        ),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(
                            'Takeaway',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: isTakeaway ? warmCream : const Color(0xFF44403C),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPaymentMethodOption({
    required String value,
    required String label,
    required IconData icon,
    required bool enabled,
  }) {
    final bool isSelected = enabled && _paymentMethod == value;
    return Expanded(
      child: InkWell(
        onTap: enabled
            ? () {
                setState(() {
                  _paymentMethod = value;
                });
              }
            : null,
        borderRadius: BorderRadius.circular(12),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
          decoration: BoxDecoration(
            color: !enabled
                ? const Color(0xFFF3F1EC)
                : (isSelected ? deepForestGreen : warmCream),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: !enabled
                  ? const Color(0xFFE5E0D8)
                  : (isSelected ? deepForestGreen : warmBorder),
              width: 1.2,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                enabled ? icon : Icons.block_rounded,
                size: 18,
                color: !enabled
                    ? const Color(0xFFA8A29E)
                    : (isSelected ? warmCream : const Color(0xFF44403C)),
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  enabled ? label : '$label (Nonaktif)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: enabled ? 13.5 : 12,
                    fontWeight: FontWeight.w700,
                    color: !enabled
                        ? const Color(0xFFA8A29E)
                        : (isSelected ? warmCream : const Color(0xFF44403C)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // --- Payment Method Selector Card ---
  Widget _buildPaymentMethodSelector() {
    return Container(
      decoration: BoxDecoration(
        color: cardWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: warmBorder, width: 1),
      ),
      padding: const EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'METODE PEMBAYARAN',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: deepForestGreen,
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(height: 11),
          Row(
            children: [
              _buildPaymentMethodOption(
                value: 'Tunai',
                label: 'Tunai',
                icon: Icons.payments_outlined,
                enabled: _storeSettings.channelTunai,
              ),
              const SizedBox(width: 10),
              _buildPaymentMethodOption(
                value: 'QRIS',
                label: 'QRIS',
                icon: Icons.qr_code_2_rounded,
                enabled: _storeSettings.channelQris,
              ),
            ],
          ),
        ],
      ),
    );
  }

  // --- Pesanan Card ---
  Widget _buildPesananCard() {
    return Container(
      decoration: BoxDecoration(
        color: cardWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: warmBorder, width: 1),
      ),
      padding: const EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Row: PESANAN
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'PESANAN (${_orderedItems.length} Jenis)',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: deepForestGreen,
                  letterSpacing: 0.6,
                ),
              ),
            ],
          ),
          if (_orderedItems.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: Text(
                  'Belum ada menu yang dipilih',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: subTextGrey,
                  ),
                ),
              ),
            )
          else
            // Ordered Items List
            ..._orderedItems.asMap().entries.map((entry) {
              final idx = entry.key;
              final order = entry.value;
              order.syncPortions();
              final isMulti = order.quantity > 1;

              return Column(
                children: [
                  if (idx > 0)
                    const Divider(height: 16, thickness: 1, color: warmBorder),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            // Title & Price
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    order.menuItem.title,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: textDark,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '@ ${_formatCurrency(order.menuItem.price)}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                      color: subTextGrey,
                                      fontFeatures: [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                ],
                              ),
                            ),

                            const SizedBox(width: 8),

                            // Quantity & Price
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 9, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: warmCream,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: warmBorder),
                                  ),
                                  child: Text(
                                    '${order.quantity}x',
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w800,
                                      color: deepForestGreen,
                                      fontFeatures: [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  _formatCurrency(order.totalPrice),
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                    color: textDark,
                                    fontFeatures: [FontFeature.tabularFigures()],
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),

                        // Pilihan Sambal penuh selebar kartu (bebas overflow di layar kecil)
                        if (order.supportsSambal) ...[
                          const SizedBox(height: 5),
                          if (!isMulti)
                            _buildSambalPickerRow(order, portionIndex: 0)
                          else
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: List.generate(
                                order.quantity,
                                (pIndex) => _buildSambalPickerRow(
                                  order,
                                  portionIndex: pIndex,
                                ),
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                ],
              );
            }),
        ],
      ),
    );
  }

  // --- Subtotal & Grand Total Summary Card ---
  Widget _buildSummaryCard() {
    Widget summaryRow(
      String label,
      String value, {
      Color? valueColor,
    }) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: subTextGrey,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              value,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: valueColor ?? textDark,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: cardWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: warmBorder, width: 1),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          summaryRow('Subtotal ($_totalPortions porsi)', _formatCurrency(_subtotal)),
          if (_packagingFee > 0)
            summaryRow(
              'Biaya Bungkus ($_totalPortions × ${_formatCurrency(_storeSettings.packagingFeePerPortion)})',
              _formatCurrency(_packagingFee),
              valueColor: warmTerracotta,
            ),
          if (_roundingAmount != 0)
            summaryRow(
              'Pembulatan Tunai',
              _formatSignedCurrency(_roundingAmount),
              valueColor: _roundingAmount > 0 ? deepForestGreen : const Color(0xFFDC2626),
            ),
          const Divider(height: 18, thickness: 1, color: warmBorder),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const Expanded(
                child: Text(
                  'TOTAL PEMBAYARAN',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: deepForestGreen,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    _formatCurrency(_grandTotal),
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: textDark,
                      letterSpacing: -0.5,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Harga menu sudah termasuk pajak',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: subTextGrey,
            ),
          ),
        ],
      ),
    );
  }

  // --- Print & Save Button ---
  Widget _buildPrintButton() {
    final bool isLocked = _isCashierLocked;
    final bool isBusy = _isPreparingPayment || _isSubmitting;

    return Container(
      width: double.infinity,
      height: 52,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: (isLocked ? const Color(0xFF991B1B) : deepForestGreen)
                .withValues(alpha: 0.22),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: ElevatedButton(
        style: ElevatedButton.styleFrom(
          backgroundColor: deepForestGreen,
          foregroundColor: warmCream,
          disabledBackgroundColor: isLocked
              ? const Color(0xFF991B1B)
              : deepForestGreen.withValues(alpha: 0.65),
          disabledForegroundColor: warmCream,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(
              color: warmCream.withValues(alpha: 0.16),
              width: 1,
            ),
          ),
          elevation: 0,
        ),
        onPressed: (isLocked || isBusy) ? null : _handlePrintAndSave,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (isBusy) ...[
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: warmCream,
                ),
              ),
              const SizedBox(width: 10),
              const Flexible(
                child: Text(
                  'MEMPROSES...',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                    color: warmCream,
                  ),
                ),
              ),
            ] else ...[
              Icon(
                isLocked ? Icons.lock_outline_rounded : Icons.print_outlined,
                size: 19,
                color: warmCream,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  isLocked
                      ? 'KASIR TERKUNCI — TOKO TUTUP'
                      : '+ SIMPAN & CETAK STRUK',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                    color: warmCream,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // --- Printer Ready Status Footer ---
  Widget _buildPrinterStatus() {
    return const Center(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.bolt_rounded,
            size: 15,
            color: warmTerracotta,
          ),
          SizedBox(width: 4),
          Flexible(
            child: Text(
              'Thermal ESC/POS Printer Siap (Kasir 01)',
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: subTextGrey,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
