import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

// ─── Color Palette ───────────────────────────────────────────────────────────
/// Curated dark-mode palette inspired by neural-circuit aesthetics.

const Color kSurfaceDark     = Color(0xFF0A0E1A);
const Color kSurfaceCard     = Color(0xFF121829);
const Color kSurfaceElevated = Color(0xFF1A2235);
const Color kBorderSubtle    = Color(0xFF252D45);

const Color kAccentCyan      = Color(0xFF0C4ECD); // Signature Blue
const Color kAccentPurple    = Color(0xFFE113A1); // Signature Magenta
const Color kAccentGreen     = Color(0xFF00E676);
const Color kAccentAmber     = Color(0xFFFFAB00);
const Color kAccentRed       = Color(0xFFFF5252);

const Color kTextPrimary     = Color(0xFFE8ECF4);
const Color kTextSecondary   = Color(0xFF8B95B0);
const Color kTextMuted       = Color(0xFF5A6380);

// ─── Gradient Presets ────────────────────────────────────────────────────────
const LinearGradient kGradientPrimary = LinearGradient(
  colors: [kAccentCyan, kAccentPurple],
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
);

const LinearGradient kGradientSuccess = LinearGradient(
  colors: [Color(0xFF00E676), Color(0xFF00BFA5)],
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
);

const LinearGradient kGradientDanger = LinearGradient(
  colors: [Color(0xFFFF5252), Color(0xFFFF1744)],
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
);

// ─── Band Colors ─────────────────────────────────────────────────────────────
const Map<String, Color> kBandColors = {
  'delta': Color(0xFF536DFE),
  'theta': Color(0xFF7C4DFF),
  'alpha': Color(0xFF00E5FF),
  'beta':  Color(0xFFE040FB),
  'gamma': Color(0xFFFF1744),
};

// ─── Channel Colors ──────────────────────────────────────────────────────────
const List<Color> kChannelColors = [
  Color(0xFF42A5F5), // Fz  – Blue
  Color(0xFF66BB6A), // C3  – Green
  Color(0xFFEF5350), // Cz  – Red
  Color(0xFFAB47BC), // C4  – Purple
  Color(0xFFFFA726), // Pz  – Orange
  Color(0xFF26A69A), // PO7 – Teal
  Color(0xFF8D6E63), // Oz  – Brown
  Color(0xFF78909C), // PO8 – Blue Grey
];

// ─── Theme Builder ───────────────────────────────────────────────────────────
ThemeData buildMindMetricTheme() {
  final base = ThemeData.dark(useMaterial3: true);

  final textTheme = GoogleFonts.interTextTheme(base.textTheme).copyWith(
    displayLarge:  GoogleFonts.inter(fontSize: 32, fontWeight: FontWeight.w700, color: kTextPrimary),
    displayMedium: GoogleFonts.inter(fontSize: 28, fontWeight: FontWeight.w700, color: kTextPrimary),
    headlineLarge: GoogleFonts.inter(fontSize: 24, fontWeight: FontWeight.w600, color: kTextPrimary),
    headlineMedium:GoogleFonts.inter(fontSize: 20, fontWeight: FontWeight.w600, color: kTextPrimary),
    titleLarge:    GoogleFonts.inter(fontSize: 18, fontWeight: FontWeight.w600, color: kTextPrimary),
    titleMedium:   GoogleFonts.inter(fontSize: 16, fontWeight: FontWeight.w500, color: kTextPrimary),
    titleSmall:    GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w500, color: kTextSecondary),
    bodyLarge:     GoogleFonts.inter(fontSize: 16, fontWeight: FontWeight.w400, color: kTextPrimary),
    bodyMedium:    GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w400, color: kTextSecondary),
    bodySmall:     GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w400, color: kTextMuted),
    labelLarge:    GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w600, color: kTextPrimary),
    labelMedium:   GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w500, color: kTextSecondary),
    labelSmall:    GoogleFonts.inter(fontSize: 10, fontWeight: FontWeight.w500, color: kTextMuted),
  );

  return base.copyWith(
    scaffoldBackgroundColor: kSurfaceDark,
    textTheme: textTheme,
    colorScheme: const ColorScheme.dark(
      surface: kSurfaceDark,
      primary: kAccentCyan,
      secondary: kAccentPurple,
      error: kAccentRed,
      onPrimary: kSurfaceDark,
      onSecondary: kTextPrimary,
      onSurface: kTextPrimary,
      onError: kTextPrimary,
      surfaceContainerHighest: kSurfaceElevated,
    ),
    cardTheme: CardThemeData(
      color: kSurfaceCard,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: kBorderSubtle, width: 1),
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: kSurfaceDark,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: GoogleFonts.inter(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        color: kTextPrimary,
      ),
      iconTheme: const IconThemeData(color: kTextSecondary),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: kSurfaceCard,
      indicatorColor: kAccentCyan.withValues(alpha: 0.15),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w600, color: kAccentCyan);
        }
        return GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w400, color: kTextMuted);
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return const IconThemeData(color: kAccentCyan, size: 22);
        }
        return const IconThemeData(color: kTextMuted, size: 22);
      }),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: kAccentCyan,
        foregroundColor: kSurfaceDark,
        elevation: 0,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: kAccentCyan,
        side: const BorderSide(color: kBorderSubtle),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w600),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: kSurfaceElevated,
      selectedColor: kAccentCyan.withValues(alpha: 0.15),
      labelStyle: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w500, color: kTextSecondary),
      side: const BorderSide(color: kBorderSubtle),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    ),
    dividerTheme: const DividerThemeData(color: kBorderSubtle, thickness: 1),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: kSurfaceElevated,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: kBorderSubtle),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: kBorderSubtle),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: kAccentCyan, width: 1.5),
      ),
      labelStyle: GoogleFonts.inter(fontSize: 14, color: kTextSecondary),
      hintStyle: GoogleFonts.inter(fontSize: 14, color: kTextMuted),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: kSurfaceElevated,
      contentTextStyle: GoogleFonts.inter(fontSize: 14, color: kTextPrimary),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      behavior: SnackBarBehavior.floating,
    ),
  );
}
