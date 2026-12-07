import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prekduadara/pages/transaksi.dart';
import 'package:prekduadara/services/order_state_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    OrderStateService.clearOrder();
    OrderStateService.resetMenuCatalog();
  });

  tearDown(() {
    OrderStateService.clearOrder();
    OrderStateService.resetMenuCatalog();
  });

  test('OrderItem enables sambal for Paket Menu & Tambahan and disables it for Minuman', () {
    const paket = MenuItemData(
      id: '1',
      title: 'Ayam Geprek Bakar + Es Teh',
      category: 'Paket Menu',
      price: 18000,
      imageUrl: '',
      description: 'Paket geprek',
    );
    const tambahanGeprek = MenuItemData(
      id: '4',
      title: 'Ayam Geprek (Tanpa Nasi)',
      category: 'Tambahan',
      price: 13000,
      imageUrl: '',
      description: 'Tambahan ayam geprek',
    );
    const tambahanLain = MenuItemData(
      id: '5',
      title: 'Nasi Putih',
      category: 'Tambahan',
      price: 5000,
      imageUrl: '',
      description: 'Tambahan nasi',
    );
    const minuman = MenuItemData(
      id: '6',
      title: 'Es Teh Manis',
      category: 'Minuman',
      price: 5000,
      imageUrl: '',
      description: 'Minuman',
    );

    final paketOrder = OrderItem(
      menuItem: paket,
      quantity: 2,
    );
    final tambahanGeprekOrder = OrderItem(
      menuItem: tambahanGeprek,
      quantity: 2,
    );
    final tambahanLainOrder = OrderItem(
      menuItem: tambahanLain,
      quantity: 1,
    );
    final minumanOrder = OrderItem(
      menuItem: minuman,
      quantity: 2,
      sambalPerPortion: ['Sambal Bawang', 'Sambal Ijo'],
      defaultSambal: 'Sambal Bawang',
    );

    expect(paketOrder.supportsSambal, isTrue);
    expect(paketOrder.sambalPerPortion, equals([null, null]));

    expect(tambahanGeprekOrder.supportsSambal, isTrue);
    expect(tambahanGeprekOrder.sambalPerPortion, equals([null, null]));

    expect(tambahanLainOrder.supportsSambal, isTrue);
    expect(tambahanLainOrder.sambalPerPortion, equals([null]));

    expect(minumanOrder.supportsSambal, isFalse);
    expect(minumanOrder.sambalPerPortion, equals([null, null]));
  });

  testWidgets(
    'TransaksiPage hides sambal picker only for Minuman and keeps it for Paket Menu & Tambahan',
    (WidgetTester tester) async {
      const paket = MenuItemData(
        id: '1',
        title: 'Ayam Geprek Biasa + Es Teh',
        category: 'Paket Menu',
        price: 17000,
        imageUrl: '',
        description: 'Paket menu',
      );
      const tambahanGeprek = MenuItemData(
        id: '4',
        title: 'Ayam Geprek (Tanpa Nasi)',
        category: 'Tambahan',
        price: 13000,
        imageUrl: '',
        description: 'Tambahan dengan kata geprek',
      );
      const tambahanLain = MenuItemData(
        id: '5',
        title: 'Nasi Putih',
        category: 'Tambahan',
        price: 5000,
        imageUrl: '',
        description: 'Tambahan nasi',
      );
      const minuman = MenuItemData(
        id: '7',
        title: 'Es Jeruk Peras',
        category: 'Minuman',
        price: 8000,
        imageUrl: '',
        description: 'Minuman segar',
      );

      // Uji khusus Minuman -> tidak ada pilihan sambal sama sekali
      await tester.pumpWidget(
        const MaterialApp(
          home: TransaksiPage(
            currentKasir: 'Rian',
            currentShift: 'Shift Pagi',
            initialMenuItems: [paket, tambahanGeprek, tambahanLain, minuman],
            initialItemCounts: {
              'Es Jeruk Peras': 2,
            },
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Es Jeruk Peras'), findsOneWidget);
      expect(find.text('Sambal: '), findsNothing);
      expect(find.textContaining('Pilih Sambal'), findsNothing);
      expect(find.textContaining('Sambal Bawang'), findsNothing);

      // Uji campuran Paket Menu + Tambahan (Geprek & non-Geprek) + Minuman:
      // Pilihan sambal muncul 3x (Paket Menu, Tambahan Geprek, Tambahan Nasi Putih), tidak muncul untuk Minuman
      OrderStateService.clearOrder();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        const MaterialApp(
          home: TransaksiPage(
            currentKasir: 'Rian',
            currentShift: 'Shift Pagi',
            initialMenuItems: [paket, tambahanGeprek, tambahanLain, minuman],
            initialItemCounts: {
              'Ayam Geprek Biasa + Es Teh': 1,
              'Ayam Geprek (Tanpa Nasi)': 1,
              'Nasi Putih': 1,
              'Es Jeruk Peras': 2,
            },
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Ayam Geprek Biasa + Es Teh'), findsOneWidget);
      expect(find.text('Ayam Geprek (Tanpa Nasi)'), findsOneWidget);
      expect(find.text('Nasi Putih'), findsOneWidget);
      expect(find.text('Es Jeruk Peras'), findsOneWidget);
      expect(find.text('Sambal: '), findsNWidgets(3));
      expect(find.text('+ Pilih Sambal'), findsNWidgets(3));
      expect(find.textContaining('Sambal Bawang'), findsNothing);

      // Pilih salah satu sambal dari picker -> berubah menjadi Sambal Matah pada item tersebut
      await tester.tap(find.text('+ Pilih Sambal').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sambal Matah'));
      await tester.pumpAndSettle();

      expect(find.text('🌶️ Sambal Matah'), findsOneWidget);
      expect(find.text('+ Pilih Sambal'), findsNWidgets(2));

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
