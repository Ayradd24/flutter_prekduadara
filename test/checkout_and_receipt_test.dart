import 'package:flutter_test/flutter_test.dart';
import 'package:prekduadara/services/api_service.dart';
import 'package:prekduadara/services/receipt_service.dart';

void main() {
  group('StoreSettingsConfig & Rounding', () {
    test('default config uses Rp 2.000/porsi and Rp 500 nearest rounding', () {
      const cfg = StoreSettingsConfig();
      expect(cfg.packagingFeePerPortion, 2000);
      expect(cfg.roundingStep, 500);
      expect(cfg.roundingMode, 'nearest');

      expect(cfg.calculateCashRounding(18000, isCash: true), 0);
      expect(cfg.calculateCashRounding(18200, isCash: true), -200);
      expect(cfg.calculateCashRounding(18300, isCash: true), 200);
      expect(cfg.calculateCashRounding(18250, isCash: true), 250);
      expect(cfg.calculateCashRounding(18300, isCash: false), 0);
    });

    test('parses /api/settings JSON response accurately', () {
      final cfg = StoreSettingsConfig.fromJson({
        'namaWarung': 'PrekDuaDara Cabang UM',
        'biayaKemasan': '2.500',
        'aturanPembulatan': 'Kelipatan Rp 500 terdekat',
        'pesanFooter': 'Matur nuwun!',
      });

      expect(cfg.namaWarung, 'PrekDuaDara Cabang UM');
      expect(cfg.packagingFeePerPortion, 2500);
      expect(cfg.roundingStep, 500);
      expect(cfg.pesanFooter, 'Matur nuwun!');
    });
  });

  group('ReceiptService ESC/POS Thermal Receipt', () {
    test('formats TAKEAWAY receipt with packaging fee, rounding, notes, and tax footer', () {
      const receipt = ReceiptData(
        receiptId: '#TRX-051226-001',
        time: '12:30',
        date: '5/12/2026',
        cashier: 'Rian',
        orderType: 'takeaway',
        paymentMethod: 'Tunai',
        items: [
          ReceiptLineItem(
            name: 'Ayam Geprek Bakar + Es Teh',
            quantity: 2,
            price: 18150,
            sambal: 'Sambal Bawang',
          ),
        ],
        subtotal: 36300,
        packagingFee: 4000,
        roundingAmount: 200,
        totalAmount: 40500,
        cashReceived: 50000,
        changeAmount: 9500,
        notes: 'Sambal dipisah, nasi setengah',
      );

      final text = ReceiptService.buildThermalReceiptText(receipt);
      expect(text, contains('TAKEAWAY'));
      expect(text, contains('Catatan: Sambal dipisah, nasi setengah'));
      expect(text, contains('Subtotal'));
      expect(text, contains('Rp 36.300'));
      expect(text, contains('Biaya Bungkus'));
      expect(text, contains('Rp 4.000'));
      expect(text, contains('Pembulatan'));
      expect(text, contains('+Rp 200'));
      expect(text, contains('TOTAL AKHIR'));
      expect(text, contains('Rp 40.500'));
      expect(text, contains('Harga menu sudah termasuk pajak'));

      // Catatan harus muncul setelah item dan sebelum Subtotal
      expect(
        text.indexOf('Catatan: Sambal dipisah, nasi setengah'),
        greaterThan(text.indexOf('2x Ayam Geprek Bakar + Es Teh')),
      );
      expect(
        text.indexOf('Catatan: Sambal dipisah, nasi setengah'),
        lessThan(text.indexOf('Subtotal')),
      );

      final bytes = ReceiptService.buildEscPosBytes(receipt);
      expect(bytes.take(2).toList(), [0x1B, 0x40]); // ESC @
    });

    test('formats DINE-IN QRIS receipt without packaging fee, rounding, or notes', () {
      const receipt = ReceiptData(
        receiptId: '#TRX-051226-002',
        time: '12:45',
        date: '5/12/2026',
        cashier: 'Siti',
        orderType: 'dine_in',
        paymentMethod: 'QRIS',
        items: [
          ReceiptLineItem(
            name: 'Ayam Geprek Biasa + Es Teh',
            quantity: 1,
            price: 17000,
          ),
        ],
        subtotal: 17000,
        packagingFee: 0,
        roundingAmount: 0,
        totalAmount: 17000,
        cashReceived: 17000,
        changeAmount: 0,
        notes: null,
      );

      final text = ReceiptService.buildThermalReceiptText(receipt);
      expect(text, contains('DINE-IN'));
      expect(text, isNot(contains('Biaya Bungkus')));
      expect(text, isNot(contains('Pembulatan')));
      expect(text, isNot(contains('Catatan:')));
      expect(text, contains('QRIS (LUNAS)'));
      expect(text, contains('Harga menu sudah termasuk pajak'));
    });
  });
}
