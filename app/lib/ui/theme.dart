import 'package:flutter/material.dart';

/// Colors, taken from the app icon: slate, print white, sky, sun and the
/// green of its check mark.
///
/// Everything that can sit next to a photo is close to neutral so that it does
/// not shift how the photo's own colors look. Text colors reach at least
/// 4.5:1 on every surface they are used on.
abstract final class AppColors {
  /// Behind photos. Exactly neutral.
  static const stage = Color(0xFF121212);

  /// Window background.
  static const base = Color(0xFF181B20);

  /// Bars, sheets and grouped content.
  static const panel = Color(0xFF20242A);

  /// Controls on a panel: fields, secondary buttons, key caps.
  static const raised = Color(0xFF2B3038);

  static const line = Color(0xFF3A414B);

  static const ink = Color(0xFFF1F2F5);
  static const inkMuted = Color(0xFFAEB5C0);
  static const inkFaint = Color(0xFF919AA7);

  /// The current photo, focus and the main action.
  static const accent = Color(0xFF6BA1FB);

  /// Decisions. Used for nothing else, so that they always mean the same.
  static const keep = Color(0xFF45C486);
  static const skip = Color(0xFFF0776E);

  /// Needs attention, without being an error.
  static const sun = Color(0xFFFBBF24);

  /// Text and icons on accent, keep, skip or sun.
  static const onBright = Color(0xFF0E131B);
}

/// Text styles for what the camera wrote: file names, counts and exposure.
///
/// Semi-condensed like the engraving on a lens barrel, with digits of equal
/// width so that numbers do not jitter while they change.
abstract final class DataText {
  static const _family = 'Barlow Semi Condensed';
  static const _features = [FontFeature.tabularFigures()];

  static const small = TextStyle(
    fontFamily: _family,
    fontWeight: FontWeight.w500,
    fontSize: 13,
    height: 16 / 13,
    fontFeatures: _features,
    color: AppColors.inkMuted,
  );

  static const medium = TextStyle(
    fontFamily: _family,
    fontWeight: FontWeight.w500,
    fontSize: 15,
    height: 20 / 15,
    fontFeatures: _features,
    color: AppColors.ink,
  );

  static const large = TextStyle(
    fontFamily: _family,
    fontWeight: FontWeight.w600,
    fontSize: 30,
    height: 34 / 30,
    fontFeatures: _features,
    color: AppColors.ink,
  );
}

/// Corner radii. Photos themselves always have square corners, like prints.
abstract final class AppRadius {
  static const control = Radius.circular(7);
  static const panel = Radius.circular(10);
}

/// Below this width the app uses its phone layout.
const compactWidth = 720.0;

/// The one theme of the app. It is dark at any system setting, because a
/// bright window around a photo makes the photo look darker than it is.
ThemeData buildAppTheme() {
  const scheme = ColorScheme.dark(
    primary: AppColors.accent,
    onPrimary: AppColors.onBright,
    primaryContainer: Color(0xFF26395A),
    onPrimaryContainer: Color(0xFFD7E5FF),
    secondary: AppColors.inkMuted,
    onSecondary: AppColors.onBright,
    secondaryContainer: AppColors.raised,
    onSecondaryContainer: AppColors.ink,
    tertiary: AppColors.sun,
    onTertiary: AppColors.onBright,
    error: AppColors.skip,
    onError: AppColors.onBright,
    errorContainer: Color(0xFF4A2A2A),
    onErrorContainer: Color(0xFFFFDAD6),
    surface: AppColors.base,
    onSurface: AppColors.ink,
    onSurfaceVariant: AppColors.inkMuted,
    surfaceContainerLowest: AppColors.stage,
    surfaceContainerLow: AppColors.base,
    surfaceContainer: AppColors.panel,
    surfaceContainerHigh: AppColors.panel,
    surfaceContainerHighest: AppColors.raised,
    outline: AppColors.line,
    outlineVariant: AppColors.line,
    inverseSurface: AppColors.ink,
    onInverseSurface: AppColors.onBright,
    surfaceTint: Colors.transparent,
  );

  const text = TextTheme(
    headlineMedium: TextStyle(
      fontFamily: 'Barlow Semi Condensed',
      fontSize: 30,
      height: 34 / 30,
      fontWeight: FontWeight.w600,
    ),
    headlineSmall: TextStyle(
      fontFamily: 'Barlow Semi Condensed',
      fontSize: 23,
      height: 28 / 23,
      fontWeight: FontWeight.w600,
    ),
    titleLarge:
        TextStyle(fontSize: 19, height: 24 / 19, fontWeight: FontWeight.w600),
    titleMedium:
        TextStyle(fontSize: 16, height: 22 / 16, fontWeight: FontWeight.w600),
    titleSmall:
        TextStyle(fontSize: 14, height: 20 / 14, fontWeight: FontWeight.w600),
    bodyLarge:
        TextStyle(fontSize: 16, height: 24 / 16, fontWeight: FontWeight.w400),
    bodyMedium:
        TextStyle(fontSize: 15, height: 22 / 15, fontWeight: FontWeight.w400),
    bodySmall:
        TextStyle(fontSize: 13, height: 18 / 13, fontWeight: FontWeight.w400),
    labelLarge:
        TextStyle(fontSize: 14, height: 20 / 14, fontWeight: FontWeight.w600),
    labelMedium:
        TextStyle(fontSize: 13, height: 16 / 13, fontWeight: FontWeight.w500),
    labelSmall:
        TextStyle(fontSize: 12, height: 16 / 12, fontWeight: FontWeight.w500),
  );

  const controlShape =
      RoundedRectangleBorder(borderRadius: BorderRadius.all(AppRadius.control));
  const buttonPadding = EdgeInsets.symmetric(horizontal: 16, vertical: 10);
  const buttonText =
      TextStyle(fontFamily: 'Barlow', fontSize: 14, fontWeight: FontWeight.w600);

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    fontFamily: 'Barlow',
    textTheme: text,
    scaffoldBackgroundColor: AppColors.base,
    dividerTheme: const DividerThemeData(
      color: AppColors.line,
      thickness: 1,
      space: 1,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: controlShape,
        padding: buttonPadding,
        textStyle: buttonText,
        disabledBackgroundColor: AppColors.raised,
        disabledForegroundColor: AppColors.inkFaint,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: controlShape,
        padding: buttonPadding,
        textStyle: buttonText,
        foregroundColor: AppColors.ink,
        side: const BorderSide(color: AppColors.line),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: controlShape,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        textStyle: buttonText,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(shape: controlShape),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        shape: controlShape,
        textStyle: buttonText,
        backgroundColor: Colors.transparent,
        foregroundColor: AppColors.inkMuted,
        selectedBackgroundColor: AppColors.raised,
        selectedForegroundColor: AppColors.ink,
        side: const BorderSide(color: AppColors.line),
      ),
    ),
    checkboxTheme: const CheckboxThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(4)),
      ),
      side: BorderSide(color: AppColors.inkFaint, width: 1.5),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: AppColors.accent,
      linearTrackColor: AppColors.raised,
      circularTrackColor: Colors.transparent,
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: AppColors.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(14)),
        side: BorderSide(color: AppColors.line),
      ),
    ),
    popupMenuTheme: const PopupMenuThemeData(
      color: AppColors.raised,
      shape: controlShape,
    ),
    tooltipTheme: const TooltipThemeData(
      waitDuration: Duration(milliseconds: 500),
      textStyle: TextStyle(
        fontFamily: 'Barlow',
        fontSize: 13,
        color: AppColors.onBright,
        fontWeight: FontWeight.w500,
      ),
      decoration: BoxDecoration(
        color: AppColors.ink,
        borderRadius: BorderRadius.all(Radius.circular(5)),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.ink,
      contentTextStyle: TextStyle(
        fontFamily: 'Barlow',
        fontSize: 14,
        color: AppColors.onBright,
        fontWeight: FontWeight.w500,
      ),
      shape: controlShape,
    ),
    navigationBarTheme: const NavigationBarThemeData(
      backgroundColor: AppColors.panel,
      indicatorColor: AppColors.raised,
      height: 64,
    ),
    navigationRailTheme: const NavigationRailThemeData(
      backgroundColor: AppColors.panel,
      indicatorColor: AppColors.raised,
    ),
  );
}
