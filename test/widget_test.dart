import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prekduadara/config/app_version.dart';
import 'package:prekduadara/main.dart';
import 'package:prekduadara/widget/app_drawer.dart';

void main() {
  testWidgets('SplashScreen displays brand and active app version', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const MyApp());
    await tester.pump(const Duration(milliseconds: 1200));

    expect(find.text('PrekDuaDara'), findsOneWidget);
    expect(find.text('Spesial Ayam Geprek & Geprek Bakar'), findsOneWidget);
    expect(
      find.text('PrekDuaDara POS Mobile • v${AppVersion.version}'),
      findsOneWidget,
    );
  });

  testWidgets('AppDrawer renders menu buttons without version footer', (
    WidgetTester tester,
  ) async {
    final scaffoldKey = GlobalKey<ScaffoldState>();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          key: scaffoldKey,
          endDrawer: const AppDrawer(
            currentPage: 'beranda',
            currentKasir: 'Rian',
            currentShift: 'Shift Pagi',
          ),
          body: const SizedBox.shrink(),
        ),
      ),
    );

    scaffoldKey.currentState!.openEndDrawer();
    await tester.pumpAndSettle();

    expect(find.text('BERANDA'), findsOneWidget);
    expect(find.text('LOG TRANSAKSI'), findsOneWidget);
    expect(find.text('TUTUP SHIFT'), findsOneWidget);
    expect(find.text('PrekDuaDara • ${AppVersion.display}'), findsNothing);
  });
}
