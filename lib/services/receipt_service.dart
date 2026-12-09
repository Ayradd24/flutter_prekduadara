import 'dart:convert';
import 'package:flutter/material.dart';

class ReceiptLineItem {
  final String name;
  final int quantity;
  final int price;
  final String? sambal;

  const ReceiptLineItem({
    required this.name,
    required this.quantity,
    required this.price,
    this.sambal,
  });

  int get lineSubtotal => price * quantity;
}

class ReceiptData {
  final String receiptId;
  final String time;
  final String? date;
  final String cashier;
  final String orderType; // 'dine_in' | 'takeaway'
  final String paymentMethod;
  final List<ReceiptLineItem> items;
  final int subtotal;
  final int packagingFee;
  final int roundingAmount;
  final int totalAmount;
  final int cashReceived;
  final int changeAmount;
  final String? notes;
  final String storeName;
  final String storeAddress;
  final String storeFooter;

  const ReceiptData({
    required this.receiptId,
    required this.time,
    this.date,
    required this.cashier,
    required this.orderType,
    required this.paymentMethod,
    required this.items,
    required this.subtotal,
    this.packagingFee = 0,
    this.roundingAmount = 0,
    required this.totalAmount,
    this.cashReceived = 0,
    this.changeAmount = 0,
    this.notes,
    this.storeName = 'PREK DUA DARA',
    this.storeAddress = '',
    this.storeFooter = '',
  });

  bool get isTakeaway => orderType.toLowerCase().trim() == 'takeaway';
  String get orderTypeHeader => isTakeaway ? 'TAKEAWAY' : 'DINE-IN';
  bool get isCash => paymentMethod.toUpperCase().contains('TUNAI');
  bool get hasNotes => notes != null && notes!.trim().isNotEmpty;
}

/// Service pembuat template struk thermal 58mm (teks ESC/POS, byte ESC/POS, & dialog preview).
class ReceiptService {
  ReceiptService._();

  static const String taxIncludedFooter = 'Harga menu sudah termasuk pajak';

  static String formatRupiah(int amount) {
    final isNeg = amount < 0;
    final digits = amount.abs().toString().replaceAllMapped(
          RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
          (Match m) => '${m[1]}.',
        );
    return isNeg ? '-Rp $digits' : 'Rp $digits';
  }

  static String formatSignedRupiah(int amount) {
    if (amount > 0) return '+${formatRupiah(amount)}';
    return formatRupiah(amount);
  }

  static String _row32(String left, String right, {int width = 32}) {
    final cleanLeft = left.trim();
    final cleanRight = right.trim();
    final spaces = width - cleanLeft.length - cleanRight.length;
    if (spaces >= 1) {
      return '$cleanLeft${' ' * spaces}$cleanRight';
    }
    final maxLeft = (width - cleanRight.length - 1).clamp(1, width);
    return '${cleanLeft.substring(0, maxLeft)} $cleanRight';
  }

  static String _center(String text, {int width = 32}) {
    final clean = text.trim();
    if (clean.length >= width) return clean;
    final pad = ((width - clean.length) / 2).floor();
    return '${' ' * pad}$clean';
  }

  /// Bangun teks struk 58mm (32 karakter/baris) siap kirim ke printer thermal ESC/POS.
  static String buildThermalReceiptText(ReceiptData data) {
    const line = '--------------------------------';
    final buf = StringBuffer();

    buf.writeln(_center(data.storeName.toUpperCase()));
    if (data.storeAddress.trim().isNotEmpty) {
      buf.writeln(_center(data.storeAddress.trim()));
    }
    buf.writeln(line);
    buf.writeln(_center('[ ${data.orderTypeHeader} ]'));
    buf.writeln(_row32('No. Struk', data.receiptId));
    buf.writeln(
      _row32(
        'Waktu',
        data.date != null && data.date!.isNotEmpty
            ? '${data.date} ${data.time}'
            : data.time,
      ),
    );
    buf.writeln(_row32('Kasir', data.cashier.replaceFirst(RegExp(r'^Kasir:\s*'), '')));
    buf.writeln(_row32('Tipe Pesanan', data.orderTypeHeader));
    buf.writeln(line);

    for (final item in data.items) {
      final itemTitle = item.sambal != null && item.sambal!.trim().isNotEmpty
          ? '${item.quantity}x ${item.name} (${item.sambal!.trim()})'
          : '${item.quantity}x ${item.name}';
      buf.writeln(itemTitle);
      buf.writeln(_row32('  @ ${formatRupiah(item.price)}', formatRupiah(item.lineSubtotal)));
    }

    if (data.hasNotes) {
      buf.writeln('');
      buf.writeln('Catatan: ${data.notes!.trim()}');
    }

    buf.writeln(line);
    buf.writeln(_row32('Subtotal', formatRupiah(data.subtotal)));
    if (data.packagingFee > 0) {
      buf.writeln(_row32('Biaya Bungkus', formatRupiah(data.packagingFee)));
    }
    if (data.roundingAmount != 0) {
      buf.writeln(_row32('Pembulatan', formatSignedRupiah(data.roundingAmount)));
    }
    buf.writeln(_row32('TOTAL AKHIR', formatRupiah(data.totalAmount)));
    buf.writeln(line);

    if (data.isCash) {
      buf.writeln(_row32('Tunai', formatRupiah(data.cashReceived)));
      buf.writeln(_row32('Kembalian', formatRupiah(data.changeAmount)));
    } else {
      buf.writeln(_row32('Metode', 'QRIS (LUNAS)'));
    }

    buf.writeln(line);
    buf.writeln(_center(taxIncludedFooter));
    if (data.storeFooter.trim().isNotEmpty) {
      buf.writeln(_center(data.storeFooter.trim()));
    }
    buf.writeln(_center('Terima Kasih!'));

    return buf.toString();
  }

  /// Bangun raw command bytes ESC/POS standar (init, align, teks struk, feed & partial cut).
  static List<int> buildEscPosBytes(ReceiptData data) {
    final bytes = <int>[];
    // ESC @ (Initialize printer)
    bytes.addAll([0x1B, 0x40]);
    // ESC a 0 (Left align default)
    bytes.addAll([0x1B, 0x61, 0x00]);
    bytes.addAll(utf8.encode(buildThermalReceiptText(data)));
    // Feed 3 lines + partial cut (GS V 66 0)
    bytes.addAll([0x0A, 0x0A, 0x0A, 0x1D, 0x56, 0x42, 0x00]);
    return bytes;
  }

  /// Tampilkan dialog Preview & Cetak Struk Thermal (ESC/POS).
  static Future<void> showReceiptPreviewDialog({
    required BuildContext context,
    required ReceiptData data,
    Color primaryGreen = const Color(0xFF1E6F38),
    VoidCallback? onPrinted,
  }) async {
    const Color textDark = Color(0xFF111111);
    const Color subTextGrey = Color(0xFF6B7280);

    Widget buildRow(
      String label,
      String value, {
      bool isBold = false,
      bool highlight = false,
    }) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: isBold ? 12.5 : 12,
                fontWeight: isBold ? FontWeight.w800 : FontWeight.w500,
                color: isBold ? textDark : const Color(0xFF4B5563),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: isBold ? 13 : 12,
                fontWeight: isBold ? FontWeight.w900 : FontWeight.w700,
                color: highlight
                    ? primaryGreen
                    : (isBold ? textDark : const Color(0xFF374151)),
              ),
            ),
          ),
        ],
      );
    }

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
        contentPadding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
        title: Column(
          children: [
            Text(
              data.storeName.toUpperCase(),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w900,
                color: textDark,
                letterSpacing: 0.8,
              ),
            ),
            if (data.storeAddress.trim().isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                data.storeAddress.trim(),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w500,
                  color: subTextGrey,
                ),
              ),
            ],
            const SizedBox(height: 8),
            // Badge Tipe Pesanan (DINE-IN / TAKEAWAY) di info atas struk
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              decoration: BoxDecoration(
                color: data.isTakeaway
                    ? const Color(0xFFFFF7ED)
                    : const Color(0xFFECFDF5),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: data.isTakeaway
                      ? const Color(0xFFEA580C)
                      : primaryGreen,
                  width: 1.2,
                ),
              ),
              child: Text(
                data.orderTypeHeader,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.8,
                  color: data.isTakeaway
                      ? const Color(0xFFC2410C)
                      : primaryGreen,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Struk ${data.receiptId} • ${data.date != null && data.date!.isNotEmpty ? '${data.date} ' : ''}${data.time}',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: subTextGrey,
              ),
            ),
            Text(
              data.cashier.startsWith('Kasir:') ? data.cashier : 'Kasir: ${data.cashier}',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: subTextGrey,
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Divider(height: 16, thickness: 1, color: Color(0xFFE5E7EB)),
              ...data.items.map(
                (d) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          d.sambal != null && d.sambal!.trim().isNotEmpty
                              ? '${d.quantity}x ${d.name} (${d.sambal!.trim()})'
                              : '${d.quantity}x ${d.name}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: textDark,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        formatRupiah(d.lineSubtotal),
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: textDark,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (data.hasNotes) ...[
                const SizedBox(height: 4),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFBEB),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFFDE68A)),
                  ),
                  child: Text(
                    'Catatan: ${data.notes!.trim()}',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF92400E),
                    ),
                  ),
                ),
              ],
              const Divider(height: 18, thickness: 1, color: Color(0xFFE5E7EB)),
              buildRow('Subtotal', formatRupiah(data.subtotal)),
              if (data.packagingFee > 0) ...[
                const SizedBox(height: 4),
                buildRow('Biaya Bungkus', formatRupiah(data.packagingFee)),
              ],
              if (data.roundingAmount != 0) ...[
                const SizedBox(height: 4),
                buildRow('Pembulatan', formatSignedRupiah(data.roundingAmount)),
              ],
              const SizedBox(height: 6),
              buildRow(
                'Total Akhir',
                formatRupiah(data.totalAmount),
                isBold: true,
              ),
              const SizedBox(height: 8),
              if (data.isCash) ...[
                buildRow('Uang Diterima (Tunai)', formatRupiah(data.cashReceived)),
                const SizedBox(height: 4),
                buildRow(
                  'Uang Kembalian',
                  formatRupiah(data.changeAmount),
                  highlight: true,
                ),
              ] else ...[
                buildRow(
                  'Metode Pembayaran',
                  'QRIS (${formatRupiah(data.totalAmount)})',
                ),
                const SizedBox(height: 4),
                buildRow('Status', 'LUNAS', highlight: true),
              ],
              const Divider(height: 18, thickness: 1, color: Color(0xFFE5E7EB)),
              const Text(
                taxIncludedFooter,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF4B5563),
                ),
              ),
              if (data.storeFooter.trim().isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(
                  data.storeFooter.trim(),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w500,
                    color: subTextGrey,
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Tutup', style: TextStyle(color: subTextGrey)),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: primaryGreen,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () {
              final escPosBytes = buildEscPosBytes(data);
              debugPrint(
                '🖨️ ESC/POS Thermal Receipt (${escPosBytes.length} bytes):\n${buildThermalReceiptText(data)}',
              );
              Navigator.pop(ctx);
              onPrinted?.call();
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Row(
                    children: [
                      const Icon(Icons.print_rounded, color: Colors.white, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          data.isCash
                              ? 'Struk ${data.receiptId} (${data.orderTypeHeader}) dicetak • Total ${formatRupiah(data.totalAmount)}, Tunai ${formatRupiah(data.cashReceived)}, Kembali ${formatRupiah(data.changeAmount)}'
                              : 'Struk ${data.receiptId} (${data.orderTypeHeader}) dicetak • QRIS ${formatRupiah(data.totalAmount)}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  duration: const Duration(seconds: 3),
                  backgroundColor: primaryGreen,
                  behavior: SnackBarBehavior.floating,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              );
            },
            icon: const Icon(Icons.print_rounded, size: 17),
            label: const Text(
              'Cetak Struk',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }
}
