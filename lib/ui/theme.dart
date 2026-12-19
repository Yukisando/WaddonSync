import 'package:flutter/material.dart';

/// WaddonSync's own look, taken from the penguin logo: night-navy, ice cyan
/// and loot gold, chunky rounded controls. Deliberately not the ColdSnap
/// tray-tools look (Nathan, 2026-12-19: "a more fun design for this app").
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

  static const success = Color(0xFF3FBF6A);
  static const warning = Color(0xFFF2B33D);
  static const error = Color(0xFFE5533F);

  // Logo colours.
  static const navy = Color(0xFF14304A); // outline ink
  static const ice = Color(0xFF3FD3DE); // left sync arrow
  static const iceDeep = Color(0xFF0E8C9C);
  static const gold = Color(0xFFF2B33D); // right sync arrow, horns
  static const goldHover = Color(0xFFF7C45E);
  static const goldPressed = Color(0xFFD99A26);
  static const goldEdge = Color(0xFFB0760F); // button rim, reads on navy and parchment
  static const tabard = Color(0xFF2E6FB8);
  static const beak = Color(0xFFF08A2C);

  static Palette of(BuildContext context) =>
      Theme.of(context).extension<Palette>()!;

  factory Palette.build({required bool dark}) {
    if (dark) {
      return const Palette(
        dark: true,
        window: Color(0xFF0E1A28),
        card: Color(0xFF16263A),
        cardBorder: Color(0xFF060C14),
        text: Color(0xFFF3F7FB),
        textSecondary: Color(0xFFA9BED3),
        textDisabled: Color(0xFF5D7187),
        control: Color(0xFF1E3350),
        controlHover: Color(0xFF26405F),
        controlPressed: Color(0xFF1A2D46),
        controlBorder: Color(0xFF2F4D70),
        controlStrong: Color(0xFF7F9AB6),
        selection: Color(0xFF24405F),
        accent: ice,
        accentHover: Color(0xFF6BE0E8),
        accentPressed: Color(0xFF2BB6C0),
        onAccent: navy,
      );
    }
    return const Palette(
      dark: false,
      window: Color(0xFFF3EFE4),
      card: Color(0xFFFFFCF5),
      cardBorder: Color(0xFFD8CDB4),
      text: navy,
      textSecondary: Color(0xFF52687E),
      textDisabled: Color(0xFFA3AEB9),
      control: Color(0xFFFFFFFF),
      controlHover: Color(0xFFF6F0E2),
      controlPressed: Color(0xFFEDE5D2),
      controlBorder: Color(0xFFCFC2A6),
      controlStrong: Color(0xFF7D8B99),
      selection: Color(0xFFE9F6F7),
      accent: iceDeep,
      accentHover: Color(0xFF13A0B1),
      accentPressed: Color(0xFF0A7482),
      onAccent: Color(0xFFFFFFFF),
    );
  }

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

const String appFont = 'Cooldown Sans';

ThemeData buildTheme(Palette c) {
  final scheme = ColorScheme(
    brightness: c.dark ? Brightness.dark : Brightness.light,
    primary: c.accent,
    onPrimary: c.onAccent,
    primaryContainer: Palette.blend(c.accent, c.card, 0.18),
    onPrimaryContainer: c.text,
    secondary: Palette.gold,
    onSecondary: Palette.navy,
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
  final shape6 = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(12),
  );
  ButtonStyle controlButton() => ButtonStyle(
    elevation: const WidgetStatePropertyAll(0),
    shape: WidgetStatePropertyAll(shape6),
    padding: const WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 16, vertical: 13),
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
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: c.cardBorder, width: 2),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.card,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: c.cardBorder, width: 2),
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
              ? Palette.goldPressed
              : s.contains(WidgetState.hovered)
              ? Palette.goldHover
              : Palette.gold,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) =>
              s.contains(WidgetState.disabled) ? c.textDisabled : Palette.navy,
        ),
        side: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled)
              ? BorderSide(color: c.controlBorder)
              : const BorderSide(color: Palette.goldEdge, width: 2),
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
        side: WidgetStatePropertyAll(
          BorderSide(color: c.controlBorder, width: 1.5),
        ),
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
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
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
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.controlBorder, width: 1.5),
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
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: c.controlBorder, width: 1.5),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.control,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: c.controlBorder),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: c.controlBorder),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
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
