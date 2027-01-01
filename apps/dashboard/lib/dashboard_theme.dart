import 'package:material_ui/material_ui.dart';

/// Material 3 light palette from the dashboard's shared Figma components.
ThemeData dashboardTheme() {
  const colors = ColorScheme.light(
    primary: Color(0xff6750a4),
    onPrimary: Colors.white,
    primaryContainer: Color(0xffeaddff),
    onPrimaryContainer: Color(0xff4f378b),
    secondary: Color(0xff625b71),
    secondaryContainer: Color(0xffe8def8),
    onSecondaryContainer: Color(0xff4a4458),
    tertiary: Color(0xff7d5260),
    tertiaryContainer: Color(0xffffd8e4),
    onTertiaryContainer: Color(0xff633b48),
    error: Color(0xffb3261e),
    errorContainer: Color(0xfff9dedc),
    onErrorContainer: Color(0xff8c1d18),
    surface: Color(0xfffef7ff),
    surfaceContainerLowest: Colors.white,
    surfaceContainerLow: Color(0xfff7f2fa),
    surfaceContainer: Color(0xfff3edf7),
    surfaceContainerHigh: Color(0xffece6f0),
    surfaceContainerHighest: Color(0xffe6e0e9),
    onSurface: Color(0xff1d1b20),
    onSurfaceVariant: Color(0xff49454f),
    outline: Color(0xff79747e),
    outlineVariant: Color(0xffcac4d0),
    inverseSurface: Color(0xff322f35),
    onInverseSurface: Color(0xfff5eff7),
    inversePrimary: Color(0xffd0bcff),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: colors,
    fontFamily: 'Noto Sans JP',
    visualDensity: VisualDensity.standard,
    appBarTheme: AppBarThemeData(
      toolbarHeight: 64,
      centerTitle: false,
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 80,
      elevation: 0,
      backgroundColor: colors.surfaceContainer,
      indicatorColor: colors.secondaryContainer,
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: colors.surfaceContainer,
      indicatorColor: colors.secondaryContainer,
    ),
    inputDecorationTheme: InputDecorationThemeData(
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    ),
  );
}
