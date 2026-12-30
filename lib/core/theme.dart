import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// AppTheme — Unified Sunrise Solar Design System for Pristine.
///
/// Matches the animated sunrise splash screen and platform launcher icons:
/// - Primary Dark Blue:  #102A43 (solar panel, AppBar, navigation, primary buttons)
/// - Secondary Blue:     #34516D (secondary text, muted borders, dawn sky)
/// - Daylight Blue:      #87CEEB (daylight sky accent)
/// - Light Sky Blue:     #B8E3F5 (soft surfaces, borders, tracks)
/// - Very Light Sky:     #EAF7FF (main scaffold background)
/// - Sunrise Yellow:     #FFD43B (sun, active navigation indicator/highlight)
/// - White:              #FFFFFF (crisp card surfaces)
/// - Muted Sage Grey:    #A5A79B (subtle secondary info, disabled controls)
class AppTheme {
  // ── Core Brand Palette ─────────────────────────────────────
  static const Color primaryDarkBlue = Color(0xFF102A43);
  static const Color secondaryBlue   = Color(0xFF34516D);
  static const Color daylightBlue    = Color(0xFF87CEEB);
  static const Color lightSkyBlue    = Color(0xFFB8E3F5);
  static const Color veryLightSky    = Color(0xFFEAF7FF);
  static const Color sunriseYellow   = Color(0xFFFFD43B);
  static const Color sageGrey        = Color(0xFFA5A79B);
  static const Color pureWhite       = Color(0xFFFFFFFF);

  // ── Surfaces ───────────────────────────────────────────────
  static const Color bgDeep       = veryLightSky;       // #EAF7FF
  static const Color bgCard       = pureWhite;          // #FFFFFF
  static const Color bgCardAlt    = lightSkyBlue;       // #B8E3F5
  static const Color bgSubtle     = Color(0xFFDDF1FC);  // Soft sky-blue tint

  // ── Typography & Borders ───────────────────────────────────
  static const Color textPrimary  = primaryDarkBlue;    // #102A43
  static const Color textSecond   = secondaryBlue;      // #34516D
  static const Color divider      = Color(0xFFC5E1F2);  // Soft daylight border
  static const Color disabled     = sageGrey;           // #A5A79B
  static const Color iconInactive = Color(0xFF6B89A6);  // Muted slate blue

  // ── Semantic Solar Accents ─────────────────────────────────
  static const Color accentGreen  = Color(0xFF2E6F52);   // Online / Healthy
  static const Color accentAmber  = secondaryBlue;       // Connecting / Advisory
  static const Color accentRed    = Color(0xFFC62828);   // Error / Fault / Critical
  static const Color accentBlue   = primaryDarkBlue;     // Voltage / Primary
  static const Color accentPurple = Color(0xFF4D4B7A);   // Current
  static const Color accentCyan   = Color(0xFF2B6F8A);   // Humidity
  static const Color accentOrange = secondaryBlue;       // Thermal / Temperature

  // Compatibility aliases mapped strictly to the approved palette.
  static const Color forestGreen      = primaryDarkBlue;
  static const Color sageGreen        = lightSkyBlue;
  static const Color solarYellow      = sunriseYellow;
  static const Color paleYellow       = accentSolarLight;
  static const Color accentSolar      = sunriseYellow;
  static const Color accentSolarLight = Color(0xFFFFF9DF);

  // ── Gradients & Backdrops ──────────────────────────────────
  static const LinearGradient primaryGradient = LinearGradient(
    colors: [primaryDarkBlue, secondaryBlue],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
  static const LinearGradient solarGradient = primaryGradient;

  static const LinearGradient skyGradient = LinearGradient(
    colors: [daylightBlue, lightSkyBlue, veryLightSky],
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
  );

  static const LinearGradient greenGradient = LinearGradient(
    colors: [Color(0xFF2E6F52), Color(0xFF1F4E39)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
  static const LinearGradient blueGradient = LinearGradient(
    colors: [primaryDarkBlue, Color(0xFF1D4468)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
  static const LinearGradient purpleGradient = LinearGradient(
    colors: [Color(0xFF4D4B7A), Color(0xFF353358)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Subtle daylight-blue gradient backdrop for auth and onboarding screens,
  /// providing seamless continuity out of the animated sunrise splash screen.
  static const BoxDecoration skyBackdropDecoration = BoxDecoration(
    gradient: LinearGradient(
      colors: [Color(0xFFC9EAFA), veryLightSky, Color(0xFFF5FBFF)],
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: [0.0, 0.52, 1.0],
    ),
  );

  // ── ThemeData ──────────────────────────────────────────────
  static ThemeData get theme {
    final base = ThemeData.light(useMaterial3: true);
    return base.copyWith(
      scaffoldBackgroundColor: bgDeep,
      disabledColor: disabled,
      colorScheme: const ColorScheme.light(
        primary: primaryDarkBlue,
        onPrimary: pureWhite,
        secondary: sunriseYellow,
        onSecondary: primaryDarkBlue,
        tertiary: daylightBlue,
        surface: bgCard,
        onSurface: textPrimary,
        error: accentRed,
        onError: pureWhite,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: primaryDarkBlue,
        foregroundColor: pureWhite,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: GoogleFonts.inter(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: pureWhite,
          letterSpacing: 0.1,
        ),
        iconTheme: const IconThemeData(color: pureWhite),
        actionsIconTheme: const IconThemeData(color: sunriseYellow),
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
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: divider),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: veryLightSky,
        labelStyle: GoogleFonts.inter(color: textSecond, fontSize: 13),
        hintStyle: GoogleFonts.inter(color: iconInactive, fontSize: 13),
        prefixIconColor: secondaryBlue,
        suffixIconColor: secondaryBlue,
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
          borderSide: const BorderSide(color: primaryDarkBlue, width: 1.6),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: primaryDarkBlue,
          foregroundColor: pureWhite,
          iconColor: pureWhite,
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
          backgroundColor: primaryDarkBlue,
          foregroundColor: pureWhite,
          iconColor: pureWhite,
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
          foregroundColor: primaryDarkBlue,
          iconColor: primaryDarkBlue,
          disabledForegroundColor: disabled,
          side: const BorderSide(color: lightSkyBlue, width: 1.3),
          backgroundColor: bgSubtle,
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
          foregroundColor: primaryDarkBlue,
          textStyle: GoogleFonts.inter(
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: primaryDarkBlue,
        linearTrackColor: lightSkyBlue,
        circularTrackColor: lightSkyBlue,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: primaryDarkBlue,
        contentTextStyle: GoogleFonts.inter(color: pureWhite, fontSize: 13),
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
        backgroundColor: primaryDarkBlue,
        indicatorColor: sunriseYellow.withValues(alpha: 0.18),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: sunriseYellow,
            );
          }
          return GoogleFonts.inter(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            color: lightSkyBlue.withValues(alpha: 0.78),
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return const IconThemeData(color: sunriseYellow, size: 22);
          }
          return IconThemeData(
            color: lightSkyBlue.withValues(alpha: 0.78),
            size: 21,
          );
        }),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: primaryDarkBlue,
        indicatorColor: sunriseYellow.withValues(alpha: 0.18),
        selectedIconTheme: const IconThemeData(color: sunriseYellow, size: 22),
        unselectedIconTheme: IconThemeData(
          color: lightSkyBlue.withValues(alpha: 0.78),
          size: 21,
        ),
        selectedLabelTextStyle: GoogleFonts.inter(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: sunriseYellow,
        ),
        unselectedLabelTextStyle: GoogleFonts.inter(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: lightSkyBlue.withValues(alpha: 0.78),
        ),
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
            color: primaryDarkBlue.withValues(alpha: 0.06),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      );
}
