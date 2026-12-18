import 'dart:io';

import 'package:flutter/material.dart';

/// ColdSnap tray-tools look (Keywee, Cropodile), in Flutter: Windows 11
/// light/dark colours, the user's Windows accent colour, Cooldown Sans, flat.
/// Same tokens as the windows-app skeleton's Theme.cs.
@immutable
class Palette extends ThemeExtension<Palette> {
  final bool dark;
  final Color window, card, cardBorder, text, textSecondary, textDisabled;
  final Color control,
      controlHover,
      controlPressed,
      controlBorder,
      controlStrong;
  final Color selection, accent, accentHover, accentPressed, onAccent;

  const Palette({
    required this.dark,
    required this.window,
    required this.card,
    required this.cardBorder,
    required this.text,
    required this.textSecondary,
    required this.textDisabled,
    required this.control,
    required this.controlHover,
    required this.controlPressed,
    required this.controlBorder,
    required this.controlStrong,
    required this.selection,
    required this.accent,
    required this.accentHover,
    required this.accentPressed,
    required this.onAccent,
  });

  static const success = Color(0xFF3FA34D);
  static const warning = Color(0xFFE89A1E);
  static const error = Color(0xFFE04B3F);

  static Palette of(BuildContext context) =>
      Theme.of(context).extension<Palette>()!;

  factory Palette.build({required bool dark, required Accent accent}) {
    if (dark) {
      final a = accent.light;
      return Palette(
        dark: true,
        window: const Color(0xFF202020),
        card: const Color(0xFF2B2B2B),
        cardBorder: const Color(0xFF1D1D1D),
        text: const Color(0xFFFFFFFF),
        textSecondary: const Color(0xFFC8C8C8),
        textDisabled: const Color(0xFF787878),
        control: const Color(0xFF373737),
        controlHover: const Color(0xFF3D3D3D),
        controlPressed: const Color(0xFF323232),
        controlBorder: const Color(0xFF454545),
        controlStrong: const Color(0xFF9A9A9A),
        selection: const Color(0xFF3A3A3A),
        accent: a,
        accentHover: blend(a, const Color(0xFF202020), 0.9),
        accentPressed: blend(a, const Color(0xFF202020), 0.8),
        onAccent: onColor(a),
      );
    }
    final a = accent.dark;
    return Palette(
      dark: false,
      window: const Color(0xFFF3F3F3),
      card: const Color(0xFFFBFBFB),
      cardBorder: const Color(0xFFE5E5E5),
      text: const Color(0xFF1B1B1B),
      textSecondary: const Color(0xFF5F5F5F),
      textDisabled: const Color(0xFFA0A0A0),
      control: const Color(0xFFFEFEFE),
      controlHover: const Color(0xFFF6F6F6),
      controlPressed: const Color(0xFFF0F0F0),
      controlBorder: const Color(0xFFD6D6D6),
      controlStrong: const Color(0xFF8A8A8A),
      selection: const Color(0xFFEBEBEB),
      accent: a,
      accentHover: blend(a, const Color(0xFFF3F3F3), 0.9),
      accentPressed: blend(a, const Color(0xFFF3F3F3), 0.8),
      onAccent: onColor(a),
    );
  }

  /// Black or white, whichever reads better on [c] (grey accents exist).
  static Color onColor(Color c) => c.computeLuminance() > 0.22
      ? const Color(0xFF000000)
      : const Color(0xFFFFFFFF);

  static Color blend(Color a, Color b, double amountA) =>
      Color.lerp(b, a, amountA)!;

  @override
  Palette copyWith() => this;

  @override
  Palette lerp(Palette? other, double t) => t < 0.5 ? this : (other ?? this);
}

/// The Windows accent colour: a lighter shade for dark backgrounds and a
/// darker one for light backgrounds, as Windows 11 does.
class Accent {
  final Color light, dark;
  const Accent(this.light, this.dark);
  static const fallback = Accent(Color(0xFF60CDFF), Color(0xFF005FB8));

  /// Reads HKCU\...\Explorer\Accent AccentPalette (Light2 and Dark1).
  static Future<Accent> load() async {
    if (!Platform.isWindows) return fallback;
    try {
      final r = await Process.run('reg', [
        'query',
        r'HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Accent',
        '/v',
        'AccentPalette',
      ]);
      final m = RegExp(
        r'AccentPalette\s+REG_BINARY\s+([0-9A-Fa-f]+)',
      ).firstMatch('${r.stdout}');
      if (m != null) {
        final hex = m.group(1)!;
        int byte(int i) =>
            int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
        if (hex.length >= 64) {
          return Accent(
            Color.fromARGB(255, byte(4), byte(5), byte(6)),
            Color.fromARGB(255, byte(16), byte(17), byte(18)),
          );
        }
      }
    } catch (_) {}
    return fallback;
  }
}

const String appFont = 'Cooldown Sans';

ThemeData buildTheme(Palette c) {
  final scheme = ColorScheme(
    brightness: c.dark ? Brightness.dark : Brightness.light,
    primary: c.accent,
    onPrimary: c.onAccent,
    primaryContainer: Palette.blend(c.accent, c.card, 0.18),
    onPrimaryContainer: c.text,
    secondary: c.accent,
    onSecondary: c.onAccent,
    secondaryContainer: c.selection,
    onSecondaryContainer: c.text,
    tertiary: c.accent,
    onTertiary: c.onAccent,
    error: Palette.error,
    onError: Colors.white,
    errorContainer: Palette.blend(Palette.error, c.card, 0.18),
    onErrorContainer: c.text,
    surface: c.window,
    onSurface: c.text,
    onSurfaceVariant: c.textSecondary,
    surfaceContainerLowest: c.window,
    surfaceContainerLow: c.card,
    surfaceContainer: c.card,
    surfaceContainerHigh: c.card,
    surfaceContainerHighest: c.control,
    outline: c.controlBorder,
    outlineVariant: c.cardBorder,
    shadow: Colors.black,
    scrim: Colors.black54,
    inverseSurface: c.text,
    onInverseSurface: c.window,
    inversePrimary: c.accent,
    surfaceTint: Colors.transparent,
  );

  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: appFont,
    brightness: scheme.brightness,
  );
  final text = base.textTheme.apply(
    fontFamily: appFont,
    bodyColor: c.text,
    displayColor: c.text,
  );
  final shape6 = RoundedRectangleBorder(borderRadius: BorderRadius.circular(6));
  ButtonStyle controlButton() => ButtonStyle(
    elevation: const WidgetStatePropertyAll(0),
    shape: WidgetStatePropertyAll(shape6),
    padding: const WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    ),
    textStyle: const WidgetStatePropertyAll(
      TextStyle(fontFamily: appFont, fontSize: 14, fontWeight: FontWeight.w600),
    ),
  );

  return base.copyWith(
    extensions: [c],
    scaffoldBackgroundColor: c.window,
    canvasColor: c.window,
    textTheme: text,
    splashFactory: NoSplash.splashFactory,
    hoverColor: c.controlHover,
    dividerColor: c.cardBorder,
    dividerTheme: DividerThemeData(color: c.cardBorder, space: 1, thickness: 1),
    appBarTheme: AppBarTheme(
      backgroundColor: c.window,
      foregroundColor: c.text,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: TextStyle(
        fontFamily: appFont,
        fontSize: 20,
        fontWeight: FontWeight.w600,
        color: c.text,
      ),
    ),
    cardTheme: CardThemeData(
      color: c.card,
      elevation: 0,
      margin: EdgeInsets.zero,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: c.cardBorder),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.card,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: c.controlBorder),
      ),
      titleTextStyle: TextStyle(
        fontFamily: appFont,
        fontSize: 20,
        fontWeight: FontWeight.w600,
        color: c.text,
      ),
      contentTextStyle: TextStyle(
        fontFamily: appFont,
        fontSize: 14,
        color: c.text,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: controlButton().copyWith(
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled)
              ? c.control
              : s.contains(WidgetState.pressed)
              ? c.accentPressed
              : s.contains(WidgetState.hovered)
              ? c.accentHover
              : c.accent,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? c.textDisabled : c.onAccent,
        ),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: controlButton().copyWith(
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.pressed)
              ? c.controlPressed
              : s.contains(WidgetState.hovered)
              ? c.controlHover
              : c.control,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? c.textDisabled : c.text,
        ),
        side: WidgetStatePropertyAll(BorderSide(color: c.controlBorder)),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        shadowColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: controlButton().copyWith(
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.pressed)
              ? c.controlPressed
              : s.contains(WidgetState.hovered)
              ? c.controlHover
              : c.control,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? c.textDisabled : c.text,
        ),
        side: WidgetStatePropertyAll(BorderSide(color: c.controlBorder)),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: controlButton().copyWith(
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? c.textDisabled : c.text,
        ),
        overlayColor: WidgetStatePropertyAll(c.controlHover),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(shape6),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? c.textDisabled : c.text,
        ),
        overlayColor: WidgetStatePropertyAll(c.controlHover),
      ),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected)
            ? (s.contains(WidgetState.disabled) ? c.textDisabled : c.accent)
            : Colors.transparent,
      ),
      checkColor: WidgetStatePropertyAll(c.onAccent),
      side: BorderSide(color: c.controlStrong, width: 1.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? c.onAccent : c.controlStrong,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? c.accent : c.control,
      ),
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? c.accent : c.controlStrong,
      ),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: c.textSecondary,
      textColor: c.text,
      shape: shape6,
      subtitleTextStyle: TextStyle(
        fontFamily: appFont,
        fontSize: 12,
        color: c.textSecondary,
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: c.accent,
      linearTrackColor: c.control,
      circularTrackColor: Colors.transparent,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: c.controlBorder),
      ),
      textStyle: TextStyle(fontFamily: appFont, fontSize: 12, color: c.text),
      waitDuration: const Duration(milliseconds: 400),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: c.card,
      contentTextStyle: TextStyle(fontFamily: appFont, color: c.text),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.card,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: c.card,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: c.controlBorder),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.control,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(6),
        borderSide: BorderSide(color: c.controlBorder),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(6),
        borderSide: BorderSide(color: c.controlBorder),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(6),
        borderSide: BorderSide(color: c.accent, width: 2),
      ),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStatePropertyAll(
        c.controlStrong.withValues(alpha: 0.6),
      ),
    ),
  );
}
