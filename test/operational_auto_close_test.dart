import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prekduadara/pages/beranda.dart';
import 'package:prekduadara/services/api_service.dart';
import 'package:prekduadara/services/order_state_service.dart';

void main() {
  group('OperationalSettingsStatus', () {
    test('parses /api/settings/operational payload and respects server lock flag', () {
      final fetchedAt = DateTime.utc(2026, 12, 7, 16, 0); // 23:00 WIB
      final status = OperationalSettingsStatus.fromJson(
        {
          'open_time': '09:30',
          'close_time': '22:00',
          'weekday_open_time': '09:30',
          'weekday_close_time': '22:00',
          'weekend_open_time': '09:00',
          'weekend_close_time': '23:00',
          'active_days': [1, 2, 3, 4, 5, 6, 7],
          'auto_close_cashier': true,
          'is_within_hours': false,
          'is_cashier_locked': true,
          'lock_message': 'Kasir terkunci otomatis karena toko sudah tutup.',
        },
        fetchedAt: fetchedAt,
      );

      expect(status.autoCloseCashier, isTrue);
      expect(status.isCashierLockedAt(now: fetchedAt), isTrue);
      expect(status.reopenInfoText(now: fetchedAt), 'Buka pukul 09:30 WIB');
    });

    test('evaluates local WIB operating hours as fallback when server flag absent', () {
      // Senin 07 Des 2026
      final openWib = DateTime.utc(2026, 12, 7, 3, 0); // 10:00 WIB
      final closedWib = DateTime.utc(2026, 12, 7, 15, 30); // 22:30 WIB

      final status = OperationalSettingsStatus.fromJson({
        'autoCloseKasir': true,
        'jamBukaWeekday': '09:30 WIB',
        'jamTutupWeekday': '22:00 WIB',
        'jamBukaWeekend': '09:00 WIB',
        'jamTutupWeekend': '23:00 WIB',
      });

      expect(status.isCashierLockedAt(now: openWib), isFalse);
      expect(status.isCashierLockedAt(now: closedWib), isTrue);
      expect(status.reopenInfoText(now: closedWib), 'Buka pukul 09:30 WIB');
    });

    test('never locks cashier when auto_close_cashier is false', () {
      final midnightWib = DateTime.utc(2026, 12, 7, 17, 0); // 00:00 WIB
      final status = OperationalSettingsStatus.fromJson({
        'auto_close_cashier': false,
        'is_cashier_locked': true,
        'open_time': '09:30',
        'close_time': '22:00',
      });

      expect(status.isCashierLockedAt(now: midnightWib), isFalse);
    });

    test('supports overnight schedule (e.g. 18:00 - 02:00 WIB)', () {
      final status = OperationalSettingsStatus.fromJson({
        'auto_close_cashier': true,
        'jamBukaWeekday': '18:00 WIB',
        'jamTutupWeekday': '02:00 WIB',
        'jamBukaWeekend': '18:00 WIB',
        'jamTutupWeekend': '02:00 WIB',
      });

      final lateNightOpen = DateTime.utc(2026, 12, 7, 18, 30); // 01:30 WIB (Selasa)
      final morningClosed = DateTime.utc(2026, 12, 7, 3, 0); // 10:00 WIB (Senin)

      expect(status.isCashierLockedAt(now: lateNightOpen), isFalse);
      expect(status.isCashierLockedAt(now: morningClosed), isTrue);
      expect(status.reopenInfoText(now: morningClosed), 'Buka pukul 18:00 WIB');
    });
  });

  group('BerandaPage Auto-Close Cashier UI', () {
    setUp(() {
      OrderStateService.clearOrder();
      OrderStateService.setMenuCatalog([
        MenuItemData(
          id: '1',
          title: 'Ayam Geprek Bakar + Es Teh',
          category: 'Paket Menu',
          price: 18000,
          imageUrl: '',
          description: 'Paket spesial',
        ),
      ]);
    });

    testWidgets('locks ordering UI when closed and unlocks after Cek Status Ulang', (
      WidgetTester tester,
    ) async {
      final closedNow = DateTime.utc(2026, 12, 7, 15, 30); // Senin 22:30 WIB
      bool isLockedOnServer = true;

      await tester.pumpWidget(
        MaterialApp(
          home: BerandaPage(
            currentKasir: 'Budi',
            currentShift: 'Shift Malam',
            checkSessionActive: (_, _) async => true,
            nowProvider: () => closedNow,
            operationalCheckInterval: const Duration(hours: 1),
            sessionCheckInterval: const Duration(hours: 1),
            fetchOperationalStatus: ({bool forceRefresh = false}) async {
              return OperationalSettingsStatus(
                autoCloseCashier: isLockedOnServer,
                serverIsCashierLocked: isLockedOnServer,
                openTime: '09:30',
                closeTime: '22:00',
                weekdayOpenTime: '09:30',
                weekdayCloseTime: '22:00',
                weekendOpenTime: '09:00',
                weekendCloseTime: '23:00',
                fetchedAt: closedNow,
              );
            },
          ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Banner kunci kasir & info jam buka tampil
      expect(find.text('Kasir Terkunci — Toko Tutup'), findsOneWidget);
      expect(
        find.text('Buka pukul 09:30 WIB • Jadwal 09:30 – 22:00 WIB'),
        findsOneWidget,
      );
      expect(find.text('Cek Status Ulang'), findsOneWidget);
      expect(find.text('Toko Tutup'), findsOneWidget);

      // Tombol (+) berubah menjadi ikon kunci & tidak menambah item
      final lockedMenuIcon = find.byIcon(Icons.lock_outline_rounded).first;
      await tester.ensureVisible(lockedMenuIcon);
      await tester.pump();
      await tester.tap(lockedMenuIcon);
      await tester.pump();
      expect(OrderStateService.getItemCount('Ayam Geprek Bakar + Es Teh'), 0);

      // Admin mematikan Auto-Close -> kasir tekan "Cek Status Ulang"
      isLockedOnServer = false;
      final recheckButton = find.text('Cek Status Ulang');
      await tester.ensureVisible(recheckButton);
      await tester.pump();
      await tester.tap(recheckButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Banner hilang, status kembali Online, tombol (+) aktif kembali
      expect(find.text('Kasir Terkunci — Toko Tutup'), findsNothing);
      expect(find.text('Online'), findsOneWidget);
      final addBtn = find.byIcon(Icons.add_rounded);
      expect(addBtn, findsOneWidget);

      await tester.ensureVisible(addBtn);
      await tester.pump();
      await tester.tap(addBtn);
      await tester.pump();
      expect(OrderStateService.getItemCount('Ayam Geprek Bakar + Es Teh'), 1);

      // Bersihkan widget tree sebelum selesai agar timer internal ikut ter-dispose
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });
}
