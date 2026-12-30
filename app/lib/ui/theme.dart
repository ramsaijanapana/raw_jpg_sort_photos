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

/// Below this height bars above and below the photos would leave them too
/// little of it. A phone held sideways has no more, nor has half the screen of
/// an upright one.
const lowHeight = 540.0;

/// How much larger than usual the person has asked their system to make text.
double textScaleOf(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(14) / 14;

/// How high a line of text in [style] is at the person's text size.
double lineHeightIn(BuildContext context, TextStyle style) =>
    MediaQuery.textScalerOf(context).scale(style.fontSize!) * style.height!;

/// How long a change takes to explain itself: a panel turning into its result,
/// a photo landing in its folder. Zero for people who asked their system for
/// less motion.
Duration motionOf(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 160);

/// How long the second click of a double click can take to come. What has
/// appeared under the pointer by then is not what it was meant for.
const doubleClickTime = Duration(milliseconds: 500);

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

  // Letter spacing is always given: where a style leaves it out, Material adds
  // its own, which was made for Roboto and pulls Barlow apart.
  TextStyle style(
    double size,
    double line,
    FontWeight weight, {
    String family = 'Barlow',
  }) =>
      TextStyle(
        fontFamily: family,
        fontSize: size,
        height: line / size,
        fontWeight: weight,
        letterSpacing: 0,
      );
  TextStyle headline(double size, double line) =>
      style(size, line, FontWeight.w600, family: 'Barlow Semi Condensed');

  final text = TextTheme(
    headlineMedium: headline(30, 34),
    headlineSmall: headline(23, 28),
    titleLarge: style(19, 24, FontWeight.w600),
    titleMedium: style(16, 22, FontWeight.w600),
    titleSmall: style(14, 20, FontWeight.w600),
    bodyLarge: style(16, 24, FontWeight.w400),
    bodyMedium: style(15, 22, FontWeight.w400),
    bodySmall: style(13, 18, FontWeight.w400),
    labelLarge: style(14, 20, FontWeight.w600),
    labelMedium: style(13, 16, FontWeight.w500),
    labelSmall: style(12, 16, FontWeight.w500),
  );

  const controlShape =
      RoundedRectangleBorder(borderRadius: BorderRadius.all(AppRadius.control));
  const buttonPadding = EdgeInsets.symmetric(horizontal: 16, vertical: 10);
  const buttonText =
      TextStyle(fontFamily: 'Barlow', fontSize: 14, fontWeight: FontWeight.w600);

  // Material marks keyboard focus with a tint too faint to find on a dark
  // panel. The ring sits outside the control, so it shows on a filled one too.
  WidgetStateProperty<BorderSide?> ringOnFocus([BorderSide? otherwise]) =>
      WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.focused)
            ? const BorderSide(
                color: AppColors.ink,
                width: 2,
                strokeAlign: BorderSide.strokeAlignOutside,
              )
            : otherwise,
      );
  final focusTint = AppColors.accent.withValues(alpha: 0.32);

  // Blue marks where you are.
  Color whereYouAre(Set<WidgetState> states) =>
      states.contains(WidgetState.selected)
          ? AppColors.accent
          : AppColors.inkMuted;

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    fontFamily: 'Barlow',
    textTheme: text,
    scaffoldBackgroundColor: AppColors.base,
    focusColor: focusTint,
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
      ).copyWith(side: ringOnFocus()),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: controlShape,
        padding: buttonPadding,
        textStyle: buttonText,
        foregroundColor: AppColors.ink,
      ).copyWith(side: ringOnFocus(const BorderSide(color: AppColors.line))),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: controlShape,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        textStyle: buttonText,
      ).copyWith(side: ringOnFocus()),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(shape: controlShape)
          .copyWith(side: ringOnFocus()),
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
      ).copyWith(
        // Segments share one border, so the focused one is tinted instead.
        overlayColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.focused) ? focusTint : null,
        ),
      ),
    ),
    listTileTheme: const ListTileThemeData(shape: controlShape),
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
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: AppColors.panel,
      indicatorColor: AppColors.raised,
      indicatorShape: controlShape,
      height: 64,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(size: 24, color: whereYouAre(states)),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => text.labelMedium!.copyWith(color: whereYouAre(states)),
      ),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: AppColors.panel,
      indicatorColor: AppColors.raised,
      indicatorShape: controlShape,
      minWidth: 72,
      selectedIconTheme: const IconThemeData(color: AppColors.accent),
      unselectedIconTheme: const IconThemeData(color: AppColors.inkMuted),
      selectedLabelTextStyle:
          text.labelMedium!.copyWith(color: AppColors.accent),
      unselectedLabelTextStyle:
          text.labelMedium!.copyWith(color: AppColors.inkMuted),
    ),
  );
}
