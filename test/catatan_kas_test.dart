import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prekduadara/pages/beranda.dart';
import 'package:prekduadara/pages/catatan_kas.dart';
import 'package:prekduadara/services/api_service.dart';
import 'package:prekduadara/widget/app_drawer.dart';

void main() {
  group('DrawerExpenseItem', () {
    test('parses backend JSON and formats WIB time concisely', () {
      final item = DrawerExpenseItem.fromJson({
        'id': 12,
        'description': 'Beli es batu 2 bungkus',
        'amount': 15000.0,
        'cashier_name': 'Budi',
        'created_at': '2026-12-07T08:30:00.000Z',
        'created_at_wib': '2026-12-07 15:30:00 WIB',
      });

      expect(item.id, 12);
      expect(item.description, 'Beli es batu 2 bungkus');
      expect(item.amount, 15000);
      expect(item.cashierName, 'Budi');
      expect(item.formattedTimeWib, '15:30 WIB');
    });
  });

  group('BerandaPage Header & Drawer Navigation', () {
    testWidgets('keeps header clean and provides shortcut pills plus drawer navigation', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: BerandaPage(
            currentKasir: 'Budi',
            currentShift: 'Shift Malam',
            checkSessionActive: (_, _) async => true,
            sessionCheckInterval: const Duration(hours: 1),
            operationalCheckInterval: const Duration(hours: 1),
            fetchOperationalStatus: ({bool forceRefresh = false}) async =>
                const OperationalSettingsStatus(autoCloseCashier: false),
          ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byType(BottomNavigationBar), findsNothing);
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.text('Beranda'), findsOneWidget);
      expect(find.text('Catatan Kas'), findsOneWidget);
      expect(find.text('Log Transaksi'), findsOneWidget);
      expect(find.byType(HamburgerMenuButton), findsOneWidget);

      await tester.tap(find.byType(HamburgerMenuButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('BERANDA'), findsOneWidget);
      expect(find.text('LOG TRANSAKSI'), findsOneWidget);
      expect(find.text('CATATAN KAS'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });

  group('CatatanKasPage', () {
    testWidgets('shows AppBar with back button, creates expense with thousand format, and deletes item', (
      WidgetTester tester,
    ) async {
      final stored = <DrawerExpenseItem>[];
      int nextId = 1;
      String? lastSubmittedCashier;

      await tester.pumpWidget(
        MaterialApp(
          home: CatatanKasPage(
            currentKasir: 'Budi',
            currentShift: 'Shift Malam',
            checkSessionActive: (_, _) async => true,
            sessionCheckInterval: const Duration(hours: 1),
            fetchExpenses: ({String period = 'today'}) async {
              final total = stored.fold<int>(0, (sum, e) => sum + e.amount);
              return DrawerExpenseListResult(
                success: true,
                items: List<DrawerExpenseItem>.from(stored),
                totalAmount: total,
              );
            },
            createExpense: ({
              required String description,
              required int amount,
              String? cashierName,
            }) async {
              lastSubmittedCashier = cashierName;
              final item = DrawerExpenseItem(
                id: nextId++,
                description: description,
                amount: amount,
                cashierName: cashierName,
                createdAtWib: '2026-12-07 16:05:00 WIB',
              );
              stored.insert(0, item);
              return {
                'success': true,
                'message': 'Pengeluaran laci berhasil dicatat',
                'item': item,
              };
            },
            deleteExpense: (int id) async {
              stored.removeWhere((e) => e.id == id);
              return {
                'success': true,
                'message': 'Catatan pengeluaran laci berhasil dihapus',
              };
            },
          ),
        ),
      );

      await tester.pumpAndSettle();

      // AppBar dengan judul & tombol Back standar, tanpa BottomNavigationBar
      expect(find.byType(AppBar), findsOneWidget);
      expect(find.text('Catatan Kas'), findsOneWidget);
      expect(find.byIcon(Icons.arrow_back_rounded), findsOneWidget);
      expect(find.byType(BottomNavigationBar), findsNothing);
      expect(find.text('Belum ada catatan pengeluaran hari ini'), findsOneWidget);
      expect(find.text('Rp 0'), findsOneWidget);

      // Input nominal dengan auto-format pemisah ribuan (15000 -> 15.000)
      final fields = find.byType(TextFormField);
      expect(fields, findsNWidgets(2));
      await tester.enterText(fields.at(0), '15000');
      await tester.pump();
      expect(find.text('15.000'), findsOneWidget);

      // Tap quick chip "Es Batu" lalu simpan
      final quickChip = find.text('Es Batu');
      await tester.ensureVisible(quickChip);
      await tester.pump();
      await tester.tap(quickChip);
      await tester.pump();

      final saveBtn = find.text('Simpan Catatan');
      await tester.ensureVisible(saveBtn);
      await tester.pump();
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      expect(lastSubmittedCashier, 'Budi');
      expect(find.text('Rp 15.000'), findsWidgets);
      expect(find.text('1 Catatan Hari Ini'), findsOneWidget);
      expect(find.text('16:05 WIB'), findsOneWidget);

      // Hapus catatan melalui konfirmasi dialog
      final deleteBtn = find.byIcon(Icons.delete_outline_rounded);
      await tester.ensureVisible(deleteBtn);
      await tester.pump();
      await tester.tap(deleteBtn);
      await tester.pumpAndSettle();

      expect(find.text('Hapus Catatan Kas?'), findsOneWidget);
      await tester.tap(find.text('Hapus'));
      await tester.pumpAndSettle();

      expect(find.text('Belum ada catatan pengeluaran hari ini'), findsOneWidget);
      expect(find.text('Rp 0'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });
}
