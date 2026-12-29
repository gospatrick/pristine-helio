import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// AppTheme — Production Industrial IoT Design System for Pristine Helio.
///
/// Core brand palette:
/// - Deep Burgundy:    #590907
/// - Warm Cream Beige: #E8D2B5
/// - Muted Sage Grey:  #A5A79B
///
/// Supporting surfaces & typography:
/// - Main background:  #F5F0E8
/// - Cards:            #FFFFFF
/// - Primary text:     #292824
/// - Secondary text:   #706E66
/// - Borders:          #DDD6C9
/// - Disabled:         #A5A79B
class AppTheme {
  // ── Core Brand Palette ─────────────────────────────────────
  static const Color deepBurgundy = Color(0xFF590907);
  static const Color warmBeige    = Color(0xFFE8D2B5);
  static const Color sageGrey     = Color(0xFFA5A79B);

  // ── Surfaces ───────────────────────────────────────────────
  static const Color bgDeep       = Color(0xFFF5F0E8); // Warm off-white background
  static const Color bgCard       = Color(0xFFFFFFFF); // Crisp white card surface
  static const Color bgCardAlt    = Color(0xFFE8D2B5); // Warm cream beige highlight
  static const Color bgSubtle     = Color(0xFFF2E8D9); // Soft beige tint for chips/fills

  // ── Typography & Borders ───────────────────────────────────
  static const Color textPrimary  = Color(0xFF292824); // Deep warm charcoal
  static const Color textSecond   = Color(0xFF706E66); // Muted warm grey
  static const Color divider      = Color(0xFFDDD6C9); // Subtle warm border
  static const Color disabled     = Color(0xFFA5A79B); // Muted sage grey
  static const Color iconInactive = Color(0xFFA5A79B); // Muted sage grey

  // ── Semantic Industrial Accents ────────────────────────────
  static const Color accentGreen  = Color(0xFF3A6B4C); // Online / Healthy / Charging
  static const Color accentAmber  = Color(0xFFB36A1E); // Connecting / Advisory
  static const Color accentRed    = Color(0xFF8C1D18); // Error / Fault / Offline
  static const Color accentBlue   = Color(0xFF3B6078); // Voltage / Electrical
  static const Color accentPurple = Color(0xFF634866); // Current
  static const Color accentCyan   = Color(0xFF3D6E70); // Humidity
  static const Color accentOrange = Color(0xFF9E4F1D); // Thermal / Temperature

  // Compatibility aliases mapped strictly to the new palette
  static const Color forestGreen      = deepBurgundy;
  static const Color sageGreen        = warmBeige;
  static const Color solarYellow      = deepBurgundy;
  static const Color goldenYellow     = warmBeige;
  static const Color paleYellow       = bgSubtle;
  static const Color accentSolar      = deepBurgundy;
  static const Color accentSolarLight = bgSubtle;

  // ── Gradients ──────────────────────────────────────────────
  static const LinearGradient burgundyGradient = LinearGradient(
    colors: [Color(0xFF590907), Color(0xFF7A1815)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
  static const LinearGradient solarGradient = burgundyGradient;

  static const LinearGradient beigeGradient = LinearGradient(
    colors: [Color(0xFFE8D2B5), Color(0xFFF5F0E8)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
  static const LinearGradient greenGradient = LinearGradient(
    colors: [Color(0xFF3A6B4C), Color(0xFF284D36)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
  static const LinearGradient blueGradient = LinearGradient(
    colors: [Color(0xFF3B6078), Color(0xFF274254)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
  static const LinearGradient purpleGradient = LinearGradient(
    colors: [Color(0xFF634866), Color(0xFF453147)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  // ── ThemeData ──────────────────────────────────────────────
  static ThemeData get theme {
    final base = ThemeData.light();
    return base.copyWith(
      scaffoldBackgroundColor: bgDeep,
      disabledColor: disabled,
      colorScheme: const ColorScheme.light(
        primary: deepBurgundy,
        onPrimary: Colors.white,
        secondary: warmBeige,
        onSecondary: textPrimary,
        tertiary: sageGrey,
        surface: bgCard,
        onSurface: textPrimary,
        error: accentRed,
        onError: Colors.white,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: bgDeep,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: GoogleFonts.inter(
          fontSize: 19,
          fontWeight: FontWeight.w700,
          color: textPrimary,
          letterSpacing: 0.1,
        ),
        iconTheme: const IconThemeData(color: textPrimary),
      ),
      cardTheme: CardThemeData(
        color: bgCard,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: divider, width: 1),
        ),
        margin: EdgeInsets.zero,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: bgCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: divider),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: bgDeep,
        labelStyle: GoogleFonts.inter(color: textSecond, fontSize: 13),
        hintStyle: GoogleFonts.inter(color: disabled, fontSize: 13),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: divider),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: divider),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: deepBurgundy, width: 1.5),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: deepBurgundy,
          foregroundColor: Colors.white,
          iconColor: Colors.white,
          disabledBackgroundColor: disabled.withValues(alpha: 0.35),
          disabledForegroundColor: textSecond,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: GoogleFonts.inter(
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: deepBurgundy,
          foregroundColor: Colors.white,
          iconColor: Colors.white,
          disabledBackgroundColor: disabled.withValues(alpha: 0.35),
          disabledForegroundColor: textSecond,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: GoogleFonts.inter(
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: deepBurgundy,
          iconColor: deepBurgundy,
          disabledForegroundColor: disabled,
          side: const BorderSide(color: divider, width: 1.2),
          backgroundColor: bgCard,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: GoogleFonts.inter(
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: deepBurgundy,
          textStyle: GoogleFonts.inter(
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: textPrimary,
        contentTextStyle: GoogleFonts.inter(color: Colors.white, fontSize: 13),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        behavior: SnackBarBehavior.floating,
      ),
      textTheme: GoogleFonts.interTextTheme(base.textTheme).copyWith(
        bodyLarge:   GoogleFonts.inter(color: textPrimary, fontSize: 15, fontWeight: FontWeight.w400),
        bodyMedium:  GoogleFonts.inter(color: textSecond,  fontSize: 13, fontWeight: FontWeight.w400),
        titleLarge:  GoogleFonts.inter(color: textPrimary, fontSize: 18, fontWeight: FontWeight.w700),
        titleMedium: GoogleFonts.inter(color: textPrimary, fontSize: 15, fontWeight: FontWeight.w600),
        labelSmall:  GoogleFonts.inter(color: textSecond,  fontSize: 11, letterSpacing: 0.8, fontWeight: FontWeight.w600),
      ),
      dividerColor: divider,
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: bgCard,
        indicatorColor: warmBeige,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w700, color: deepBurgundy);
          }
          return GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w500, color: iconInactive);
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return const IconThemeData(color: deepBurgundy, size: 22);
          }
          return const IconThemeData(color: iconInactive, size: 21);
        }),
      ),
    );
  }

  /// Backward-compatible getter pointing to the production theme.
  static ThemeData get dark => theme;

  // ── Shared Card Decoration ─────────────────────────────────
  static BoxDecoration cardDecoration({
    Color? color,
    LinearGradient? gradient,
    double radius = 18,
    Color? borderColor,
  }) =>
      BoxDecoration(
        color: gradient == null ? (color ?? bgCard) : null,
        gradient: gradient,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor ?? divider, width: 1),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF292824).withValues(alpha: 0.04),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      );
}
