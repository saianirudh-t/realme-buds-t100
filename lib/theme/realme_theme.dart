import 'package:flutter/material.dart';

class RealmeColors {
  static const Color yellow = Color(0xFFFFC915);
  static const Color yellowDeep = Color(0xFFE5A900);
  static const Color yellowSoft = Color(0xFFFFF6D6);
  static const Color yellowSoftDark = Color(0xFF332B10);

  // Light theme (realme Link reference)
  static const Color lightBg = Color(0xFFF4F5F7);
  static const Color lightCard = Color(0xFFFFFFFF);
  static const Color lightText = Color(0xFF17191E);
  static const Color lightSubtext = Color(0xFF6B7280);
  static const Color lightDivider = Color(0xFFECEEF2);

  // Dark theme
  static const Color darkBg = Color(0xFF0E1014);
  static const Color darkCard = Color(0xFF171A21);
  static const Color darkText = Color(0xFFF3F4F6);
  static const Color darkSubtext = Color(0xFF9CA3AF);
  static const Color darkDivider = Color(0xFF252A34);

  // Semantic
  static const Color green = Color(0xFF1DB954);
  static const Color red = Color(0xFFEF4444);
  static const Color amber = Color(0xFFF59E0B);
}

class RealmeTheme {
  static ThemeData light() {
    final base = ThemeData.light(useMaterial3: true);
    return base.copyWith(
      scaffoldBackgroundColor: RealmeColors.lightBg,
      colorScheme: ColorScheme.fromSeed(
        seedColor: RealmeColors.yellow,
        brightness: Brightness.light,
        primary: RealmeColors.yellow,
        onPrimary: RealmeColors.lightText,
        surface: RealmeColors.lightCard,
        onSurface: RealmeColors.lightText,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: RealmeColors.lightBg,
        foregroundColor: RealmeColors.lightText,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: RealmeColors.lightText,
          fontSize: 19,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.2,
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: RealmeColors.lightDivider,
        thickness: 1,
        space: 1,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => Colors.white,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? RealmeColors.yellow
              : const Color(0xFFD6DAE1),
        ),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
    );
  }

  static ThemeData dark() {
    final base = ThemeData.dark(useMaterial3: true);
    return base.copyWith(
      scaffoldBackgroundColor: RealmeColors.darkBg,
      colorScheme: ColorScheme.fromSeed(
        seedColor: RealmeColors.yellow,
        brightness: Brightness.dark,
        primary: RealmeColors.yellow,
        onPrimary: RealmeColors.lightText,
        surface: RealmeColors.darkCard,
        onSurface: RealmeColors.darkText,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: RealmeColors.darkBg,
        foregroundColor: RealmeColors.darkText,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: RealmeColors.darkText,
          fontSize: 19,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.2,
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: RealmeColors.darkDivider,
        thickness: 1,
        space: 1,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => Colors.white,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? RealmeColors.yellow
              : const Color(0xFF343A46),
        ),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
    );
  }
}

class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: isDark ? RealmeColors.darkCard : RealmeColors.lightCard,
        borderRadius: BorderRadius.circular(20),
        boxShadow: isDark
            ? const []
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.035),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
      ),
      padding: padding,
      child: child,
    );
  }
}
