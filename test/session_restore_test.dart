import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prekduadara/pages/beranda.dart';
import 'package:prekduadara/pages/login.dart';
import 'package:prekduadara/pages/splash_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('SplashScreen navigates to BerandaPage when active session exists',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SplashScreen(
          loadSavedSession: () async => (
            token: 'token_orang_123',
            kasir: 'Orang',
            shift: 'Shift Malam',
          ),
          checkKasirActive: (kasir) async => kasir == 'Orang',
          clearSavedSession: () async {},
        ),
      ),
    );

    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pump(const Duration(milliseconds: 700));

    expect(find.byType(BerandaPage), findsOneWidget);
    expect(find.byType(LoginPage), findsNothing);
    expect(find.text('Kasir: Orang'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'SplashScreen clears session and navigates to LoginPage when shift closed from web',
      (WidgetTester tester) async {
    bool cleared = false;

    await tester.pumpWidget(
      MaterialApp(
        home: SplashScreen(
          loadSavedSession: () async => (
            token: 'token_orang_123',
            kasir: 'Orang',
            shift: 'Shift Malam',
          ),
          checkKasirActive: (_) async => false,
          clearSavedSession: () async {
            cleared = true;
          },
        ),
      ),
    );

    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pump(const Duration(milliseconds: 700));

    expect(cleared, isTrue);
    expect(find.byType(LoginPage), findsOneWidget);
    expect(find.byType(BerandaPage), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('SplashScreen navigates to LoginPage when no saved session exists',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SplashScreen(
          loadSavedSession: () async => null,
          checkKasirActive: (_) async => true,
          clearSavedSession: () async {},
        ),
      ),
    );

    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pump(const Duration(milliseconds: 700));

    expect(find.byType(LoginPage), findsOneWidget);
    expect(find.byType(BerandaPage), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
