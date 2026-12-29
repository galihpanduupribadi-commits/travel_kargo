import 'package:flutter/material.dart';

class AppColors {
  // Signature Laju Royal Blue Palette (matches Laju mockup & logo)
  static const Color goGreen = Color(0xFF1E4DD8);
  static const Color goGreenDark = Color(0xFF1438B8);
  static const Color goGreenDeep = Color(0xFF0D247A);
  static const Color goGreenGlow = Color(0xFF60A5FA);
  static const Color goGreenSoft = Color(0xFFEBF2FF);

  // Secondary Accents (Sky Blue & Warm Gold/Amber)
  static const Color goBlue = Color(0xFF2563EB);
  static const Color goBlueDark = Color(0xFF1E3A8A);
  static const Color goBlueSoft = Color(0xFFEFF6FF);

  static const Color goOrange = Color(0xFFF59E0B);
  static const Color goOrangeSoft = Color(0xFFFFF4D6);

  static const Color goPurple = Color(0xFF4F46E5);
  static const Color goPurpleSoft = Color(0xFFEEF2FF);

  static const Color danger = Color(0xFFE11D48);
  static const Color dangerSoft = Color(0xFFFFF1F2);

  // Clean Surfaces & Typography
  static const Color surfaceBg = Color(0xFFF4F7FC);
  static const Color inputFill = Color(0xFFF5F8FE);
  static const Color cardBorder = Color(0xFFE2E8F5);
  static const Color textPrimary = Color(0xFF0F172A);
  static const Color textSecondary = Color(0xFF5B6B82);
  static const Color darkInk = Color(0xFF0F1B33);
}

const _fontFamily = 'Plus Jakarta Sans';
const _fontFallback = ['Inter', 'Segoe UI', 'Roboto', 'sans-serif'];

/// Responsive wrapper so web/desktop views feel like a crisp modern mobile super-app
/// while mobile screens stay edge-to-edge.
class AppViewport extends StatelessWidget {
  final Widget child;
  final double maxWidth;
  final bool shrinkHeight;

  const AppViewport({
    super.key,
    required this.child,
    this.maxWidth = 560,
    this.shrinkHeight = false,
  });

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      heightFactor: shrinkHeight ? 1.0 : null,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: SizedBox(
          width: double.infinity,
          child: child,
        ),
      ),
    );
  }
}

List<BoxShadow> softCardShadow([Color? tint]) => [
      BoxShadow(
        color: (tint ?? AppColors.darkInk).withValues(alpha: 0.06),
        blurRadius: 20,
        offset: const Offset(0, 8),
      ),
    ];

ThemeData buildAppTheme() {
  final colorScheme = ColorScheme.fromSeed(
    seedColor: AppColors.goGreen,
    primary: AppColors.goGreen,
    onPrimary: Colors.white,
    secondary: AppColors.goBlue,
    onSecondary: Colors.white,
    secondaryContainer: AppColors.goGreenSoft,
    onSecondaryContainer: AppColors.goGreenDark,
    surface: Colors.white,
  );

  final baseTextTheme = ThemeData.light().textTheme.apply(
        fontFamily: _fontFamily,
        fontFamilyFallback: _fontFallback,
        bodyColor: AppColors.textPrimary,
        displayColor: AppColors.textPrimary,
      );

  final modernTextTheme = baseTextTheme.copyWith(
    headlineSmall: baseTextTheme.headlineSmall?.copyWith(
      fontWeight: FontWeight.w800,
      letterSpacing: -0.5,
      height: 1.2,
    ),
    titleLarge: baseTextTheme.titleLarge?.copyWith(
      fontWeight: FontWeight.w800,
      letterSpacing: -0.4,
    ),
    titleMedium: baseTextTheme.titleMedium?.copyWith(
      fontWeight: FontWeight.w700,
      letterSpacing: -0.2,
    ),
    titleSmall: baseTextTheme.titleSmall?.copyWith(
      fontWeight: FontWeight.w700,
      letterSpacing: -0.1,
    ),
    bodyLarge: baseTextTheme.bodyLarge?.copyWith(
      height: 1.45,
      color: AppColors.textPrimary,
    ),
    bodyMedium: baseTextTheme.bodyMedium?.copyWith(
      height: 1.4,
      color: AppColors.textPrimary,
    ),
    bodySmall: baseTextTheme.bodySmall?.copyWith(
      height: 1.35,
      color: AppColors.textSecondary,
    ),
    labelLarge: baseTextTheme.labelLarge?.copyWith(
      fontWeight: FontWeight.w700,
      letterSpacing: 0.1,
    ),
  );

  return ThemeData(
    useMaterial3: true,
    fontFamily: _fontFamily,
    fontFamilyFallback: _fontFallback,
    textTheme: modernTextTheme,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: AppColors.surfaceBg,
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.white,
      foregroundColor: AppColors.textPrimary,
      surfaceTintColor: Colors.white,
      elevation: 0,
      scrolledUnderElevation: 0.5,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontFamily: _fontFamily,
        fontFamilyFallback: _fontFallback,
        color: AppColors.textPrimary,
        fontSize: 18,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.35,
      ),
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      surfaceTintColor: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: AppColors.cardBorder),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return AppColors.goGreen.withValues(alpha: 0.35);
          }
          if (states.contains(WidgetState.pressed)) {
            return AppColors.goGreenDark;
          }
          if (states.contains(WidgetState.hovered)) {
            return const Color(0xFF2B62F6);
          }
          return AppColors.goGreen;
        }),
        foregroundColor: WidgetStateProperty.all(Colors.white),
        elevation: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled) ||
              states.contains(WidgetState.pressed)) {
            return 0;
          }
          if (states.contains(WidgetState.hovered)) return 3;
          return 0;
        }),
        shadowColor: WidgetStateProperty.all(
          AppColors.goGreen.withValues(alpha: 0.35),
        ),
        minimumSize: WidgetStateProperty.all(const Size(0, 48)),
        padding: WidgetStateProperty.all(
          const EdgeInsets.symmetric(horizontal: 22, vertical: 13),
        ),
        shape: WidgetStateProperty.all(const StadiumBorder()),
        textStyle: WidgetStateProperty.all(
          const TextStyle(
            fontFamily: _fontFamily,
            fontFamilyFallback: _fontFallback,
            fontWeight: FontWeight.w700,
            fontSize: 14,
            letterSpacing: 0.1,
          ),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.hovered) ||
              states.contains(WidgetState.pressed)) {
            return AppColors.goGreenSoft;
          }
          return Colors.white;
        }),
        foregroundColor: WidgetStateProperty.all(AppColors.goGreenDark),
        side: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.hovered) ||
              states.contains(WidgetState.pressed)) {
            return const BorderSide(color: AppColors.goGreen, width: 1.4);
          }
          return const BorderSide(color: AppColors.cardBorder, width: 1.3);
        }),
        minimumSize: WidgetStateProperty.all(const Size(0, 46)),
        padding: WidgetStateProperty.all(
          const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
        ),
        shape: WidgetStateProperty.all(const StadiumBorder()),
        textStyle: WidgetStateProperty.all(
          const TextStyle(
            fontFamily: _fontFamily,
            fontFamilyFallback: _fontFallback,
            fontWeight: FontWeight.w700,
            fontSize: 13.5,
          ),
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AppColors.goGreenDark,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(
          fontFamily: _fontFamily,
          fontFamilyFallback: _fontFallback,
          fontWeight: FontWeight.w700,
          fontSize: 13.5,
        ),
      ),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: AppColors.goGreen,
      foregroundColor: Colors.white,
      elevation: 4,
      extendedPadding: EdgeInsets.symmetric(horizontal: 22, vertical: 14),
      shape: StadiumBorder(),
      extendedTextStyle: TextStyle(
        fontFamily: _fontFamily,
        fontFamilyFallback: _fontFallback,
        fontWeight: FontWeight.w800,
        fontSize: 14,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: Colors.white,
      selectedColor: AppColors.goGreen,
      side: const BorderSide(color: AppColors.cardBorder),
      shape: const StadiumBorder(),
      labelStyle: const TextStyle(
        fontFamily: _fontFamily,
        fontFamilyFallback: _fontFallback,
        fontWeight: FontWeight.w600,
        fontSize: 13,
        color: AppColors.textPrimary,
      ),
      secondaryLabelStyle: const TextStyle(
        fontFamily: _fontFamily,
        fontFamilyFallback: _fontFallback,
        fontWeight: FontWeight.w700,
        fontSize: 13,
        color: Colors.white,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.inputFill,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: AppColors.cardBorder),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: AppColors.cardBorder),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: AppColors.goGreen, width: 1.8),
      ),
      labelStyle: const TextStyle(
        fontFamily: _fontFamily,
        fontFamilyFallback: _fontFallback,
        color: AppColors.textSecondary,
        fontWeight: FontWeight.w500,
      ),
      hintStyle: const TextStyle(
        fontFamily: _fontFamily,
        fontFamilyFallback: _fontFallback,
        color: AppColors.textSecondary,
      ),
    ),
    tabBarTheme: const TabBarThemeData(
      labelColor: AppColors.goGreenDark,
      unselectedLabelColor: AppColors.textSecondary,
      indicatorColor: AppColors.goGreen,
      indicatorSize: TabBarIndicatorSize.label,
      labelStyle: TextStyle(
        fontFamily: _fontFamily,
        fontFamilyFallback: _fontFallback,
        fontWeight: FontWeight.w800,
        fontSize: 13.5,
      ),
      unselectedLabelStyle: TextStyle(
        fontFamily: _fontFamily,
        fontFamilyFallback: _fontFallback,
        fontWeight: FontWeight.w600,
        fontSize: 13.5,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.darkInk,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
      titleTextStyle: const TextStyle(
        fontFamily: _fontFamily,
        fontFamilyFallback: _fontFallback,
        color: AppColors.textPrimary,
        fontSize: 18,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.3,
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
  );
}
