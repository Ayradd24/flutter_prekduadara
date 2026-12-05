import 'dart:async';
import 'package:flutter/material.dart';
import '../config/app_version.dart';
import '../services/api_service.dart';
import '../services/secure_storage_service.dart';
import '../services/settings_service.dart';
import 'beranda.dart';
import 'login.dart';

typedef SavedSessionRecord = ({String token, String kasir, String shift});

class SplashScreen extends StatefulWidget {
  final Future<SavedSessionRecord?> Function()? loadSavedSession;
  final Future<bool> Function(String kasir)? checkKasirActive;
  final Future<void> Function()? clearSavedSession;

  const SplashScreen({
    super.key,
    this.loadSavedSession,
    this.checkKasirActive,
    this.clearSavedSession,
  });

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _logoScaleAnimation;
  late Animation<double> _logoFadeAnimation;
  late Animation<Offset> _textSlideAnimation;
  late Animation<double> _textFadeAnimation;
  late final Future<Widget> _targetPageFuture;
  Timer? _navigationTimer;

  @override
  void initState() {
    super.initState();

    // Durasi total animasi masuk berurutan (staggered animation) 1.2 detik
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );

    // Tahap 1 (0% - 55%): Logo membesar (0.3 -> 1.0) & fade-in (0.0 -> 1.0)
    _logoScaleAnimation = Tween<double>(begin: 0.3, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.0, 0.55, curve: Curves.easeOutBack),
      ),
    );

    _logoFadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.0, 0.55, curve: Curves.easeOutCubic),
      ),
    );

    // Tahap 2 (45% - 100%): Judul & subjudul meluncur turun dari bawah logo + fade-in
    _textSlideAnimation = Tween<Offset>(
      begin: const Offset(0, -0.35),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.45, 1.0, curve: Curves.easeOutCubic),
      ),
    );

    _textFadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.45, 1.0, curve: Curves.easeOutCubic),
      ),
    );

    _controller.forward();
    _targetPageFuture = _resolveInitialPage();
    _handleNavigation();
  }

  Future<Widget> _resolveInitialPage() async {
    try {
      final session = await (widget.loadSavedSession?.call() ??
          SecureStorageService().getSavedSession());
      if (session == null) {
        return const LoginPage();
      }

      final expectedPasskeyVersion = widget.checkKasirActive == null
          ? await SecureStorageService().getPasskeyVersion()
          : null;
      final isActive = await (widget.checkKasirActive?.call(session.kasir) ??
              ApiService.isKasirActive(
                session.kasir,
                expectedPasskeyVersion: expectedPasskeyVersion,
              ))
          .timeout(const Duration(seconds: 3), onTimeout: () => true);

      if (!isActive) {
        await (widget.clearSavedSession?.call() ??
            SecureStorageService().deleteAuthToken());
        return const LoginPage();
      }

      await SettingsService.setLastKasir(session.kasir);
      return BerandaPage(
        currentKasir: session.kasir,
        currentShift: session.shift,
      );
    } catch (e) {
      debugPrint('Error memulihkan sesi di SplashScreen: $e');
      return const LoginPage();
    }
  }

  @override
  void dispose() {
    _navigationTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _handleNavigation() {
    // Tahan splash screen selama 2.5 detik agar seluruh animasi tampil nyaman
    _navigationTimer = Timer(const Duration(milliseconds: 2500), () async {
      final targetPage = await _targetPageFuture;
      if (!mounted) return;

      Navigator.of(context).pushReplacement(
        PageRouteBuilder(
          transitionDuration: const Duration(milliseconds: 600),
          pageBuilder: (context, animation, secondaryAnimation) => targetPage,
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            return FadeTransition(opacity: animation, child: child);
          },
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    // Palet identitas visual PrekDuaDara (selaras dengan versi web)
    const Color warmCream = Color(0xFFF7F5EE);
    const Color deepForestGreen = Color(0xFF153B2B);
    const Color warmDarkGray = Color(0xFF44403C);
    const Color warmTerracotta = Color(0xFFD96B27);
    const Color mutedStone = Color(0xFF78716C);

    return Scaffold(
      backgroundColor: warmCream,
      body: SafeArea(
        child: Stack(
          children: [
            // Konten Tengah (Logo & Identitas Brand dengan Staggered Animation)
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Tahap 1: Lingkaran putih bersih ber-shadow halus + logo
                    FadeTransition(
                      opacity: _logoFadeAnimation,
                      child: ScaleTransition(
                        scale: _logoScaleAnimation,
                        child: Container(
                          width: 172,
                          height: 172,
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: deepForestGreen.withValues(alpha: 0.08),
                                blurRadius: 28,
                                spreadRadius: 2,
                                offset: const Offset(0, 10),
                              ),
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.04),
                                blurRadius: 12,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: ClipOval(
                            child: Image.asset(
                              'assets/images/logo.png',
                              fit: BoxFit.cover,
                              errorBuilder: (context, error, stackTrace) {
                                // Fallback jika asset belum termuat
                                return Container(
                                  decoration: const BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: deepForestGreen,
                                  ),
                                  child: const Center(
                                    child: Icon(
                                      Icons.restaurant,
                                      size: 64,
                                      color: Colors.white,
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 28),

                    // Tahap 2: Judul & subjudul meluncur turun dari bawah logo
                    FadeTransition(
                      opacity: _textFadeAnimation,
                      child: SlideTransition(
                        position: _textSlideAnimation,
                        child: const Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'PrekDuaDara',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontFamily: 'serif',
                                fontFamilyFallback: [
                                  'Georgia',
                                  'Times New Roman',
                                  'serif',
                                ],
                                fontSize: 32,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.3,
                                height: 1.15,
                                color: deepForestGreen,
                              ),
                            ),
                            SizedBox(height: 8),
                            Text(
                              'Spesial Ayam Geprek & Geprek Bakar',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                                letterSpacing: 0.2,
                                color: warmDarkGray,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Indikator Loading & Versi Aplikasi di Bagian Bawah
            Positioned(
              left: 0,
              right: 0,
              bottom: 36,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 26,
                    height: 26,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.8,
                      strokeCap: StrokeCap.round,
                      valueColor: AlwaysStoppedAnimation<Color>(warmTerracotta),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'PrekDuaDara POS Mobile • v${AppVersion.version}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      letterSpacing: 0.3,
                      color: mutedStone,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

