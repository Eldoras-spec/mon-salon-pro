import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'app_colors.dart';

/// Rayons et espacements de base (maquettes).
class AppRadius {
  static const card = 20.0;
  static const hero = 24.0;
  static const sheet = 30.0;
  static const field = 16.0;
  static const pill = 999.0;
}

class AppSpace {
  static const screen = 20.0;
  static const gap = 16.0;
  static const tight = 8.0;
  static const minTouch = 44.0;
}

/// Styles de texte : Playfair Display (titres, chiffres) + Plus Jakarta Sans.
class AppText {
  static TextStyle display(double size, {FontWeight w = FontWeight.w800, Color c = AppColors.greenDeep}) =>
      GoogleFonts.playfairDisplay(fontSize: size, fontWeight: w, color: c, letterSpacing: -0.5, height: 1.1);

  static TextStyle title([double size = 28]) => display(size, w: FontWeight.w700);

  static TextStyle body(double size, {FontWeight w = FontWeight.w500, Color c = AppColors.greenDeep, double? h}) =>
      GoogleFonts.plusJakartaSans(fontSize: size, fontWeight: w, color: c, height: h);

  static TextStyle label({Color c = AppColors.green}) =>
      GoogleFonts.plusJakartaSans(fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 1.2, color: c);

  static TextStyle muted([double size = 13]) => body(size, c: AppColors.textMuted);
}

class AppShadows {
  static const card = [
    BoxShadow(color: Color(0x0A2E3A28), blurRadius: 2, offset: Offset(0, 1)),
    BoxShadow(color: Color(0x0F2E3A28), blurRadius: 24, offset: Offset(0, 8)),
  ];
  static const cta = [BoxShadow(color: Color(0x47558148), blurRadius: 16, offset: Offset(0, 6))];
  static const hero = [BoxShadow(color: Color(0x382E3A28), blurRadius: 28, offset: Offset(0, 12))];
}

class AppTheme {
  static ThemeData get lightTheme {
    TextStyle playfair(FontWeight w) =>
        GoogleFonts.playfairDisplay(fontWeight: w, color: AppColors.greenDeep, letterSpacing: -0.5);
    final fieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadius.field),
      borderSide: const BorderSide(color: AppColors.border),
    );
    final buttonShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.field));

    return ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: AppColors.green,
        primary: AppColors.green,
        secondary: AppColors.textMuted,
        surface: AppColors.white,
      ),
      scaffoldBackgroundColor: AppColors.cream,
      dividerColor: AppColors.divider,
      dividerTheme: const DividerThemeData(color: AppColors.divider, thickness: 1, space: 1),

      // Typography
      textTheme: GoogleFonts.plusJakartaSansTextTheme().copyWith(
        displayLarge: playfair(FontWeight.w800),
        displayMedium: playfair(FontWeight.w800),
        displaySmall: playfair(FontWeight.w700),
        headlineLarge: playfair(FontWeight.w700),
        headlineMedium: playfair(FontWeight.w700),
        headlineSmall: playfair(FontWeight.w700),
        titleLarge: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700, color: AppColors.greenDeep),
        titleMedium: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w600, color: AppColors.greenDeep),
        bodyLarge: GoogleFonts.plusJakartaSans(color: AppColors.greenDeep),
        bodyMedium: GoogleFonts.plusJakartaSans(color: AppColors.textMuted),
      ),

      appBarTheme: AppBarTheme(
        backgroundColor: AppColors.cream,
        surfaceTintColor: Colors.transparent,
        foregroundColor: AppColors.greenDeep,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: AppText.title(22),
        iconTheme: const IconThemeData(color: AppColors.greenDeep),
      ),

      cardTheme: CardThemeData(
        color: AppColors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.card)),
      ),

      // Input Decoration
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.white,
        contentPadding: const EdgeInsets.symmetric(vertical: 15, horizontal: 14),
        border: fieldBorder,
        enabledBorder: fieldBorder,
        focusedBorder: fieldBorder.copyWith(borderSide: const BorderSide(color: AppColors.green, width: 2)),
        hintStyle: AppText.body(14.5, c: AppColors.textDisabled, w: FontWeight.w600),
      ),

      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.green,
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 24),
          shape: buttonShape,
          textStyle: GoogleFonts.plusJakartaSans(fontSize: 16, fontWeight: FontWeight.w700),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.green,
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 24),
          shape: buttonShape,
          textStyle: GoogleFonts.plusJakartaSans(fontSize: 16, fontWeight: FontWeight.w700),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.greenDeep,
          side: const BorderSide(color: AppColors.border, width: 1.5),
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 24),
          shape: buttonShape,
          textStyle: GoogleFonts.plusJakartaSans(fontSize: 15, fontWeight: FontWeight.w700),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: AppColors.green,
          textStyle: GoogleFonts.plusJakartaSans(fontSize: 14.5, fontWeight: FontWeight.w700),
        ),
      ),

      chipTheme: ChipThemeData(
        backgroundColor: AppColors.white,
        selectedColor: AppColors.greenDark,
        side: const BorderSide(color: AppColors.border),
        shape: const StadiumBorder(),
        labelStyle: AppText.body(13, w: FontWeight.w700),
        secondaryLabelStyle: AppText.body(13, w: FontWeight.w700, c: AppColors.cream),
        checkmarkColor: AppColors.cream,
      ),

      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: AppColors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.sheet))),
        dragHandleColor: Color(0xFFDDD6CA),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: AppColors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.hero)),
        titleTextStyle: AppText.title(22),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppColors.greenDark,
        contentTextStyle: AppText.body(14, w: FontWeight.w600, c: AppColors.cream),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.field)),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((s) => Colors.white),
        trackColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? AppColors.green : AppColors.beigeDark),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: AppColors.greenDark,
        foregroundColor: Colors.white,
        shape: CircleBorder(),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: AppColors.greenDark,
        unselectedLabelColor: AppColors.textMuted,
        indicatorColor: AppColors.green,
        labelStyle: AppText.body(14, w: FontWeight.w700),
        unselectedLabelStyle: AppText.body(14, w: FontWeight.w600),
      ),
    );
  }
}
