import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

/// 分类色系 ThemeExtension（design-system tokens.colors 分类色系）。
/// Material 3 ColorScheme 之外的暖盘专用色统一从这里取，禁止散落硬编码。
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.olive,
    required this.oliveSoft,
    required this.oliveText,
    required this.rose,
    required this.roseSoft,
    required this.teal,
    required this.tealSoft,
    required this.violet,
    required this.violetSoft,
    required this.gold,
    required this.goldSoft,
    required this.goldTextOnSoft,
    required this.inkFaint,
    required this.toastBg,
    required this.toastText,
  });

  final Color olive;
  final Color oliveSoft;
  final Color oliveText;
  final Color rose;
  final Color roseSoft;
  final Color teal;
  final Color tealSoft;
  final Color violet;
  final Color violetSoft;
  final Color gold;
  final Color goldSoft;
  final Color goldTextOnSoft;
  final Color inkFaint;
  final Color toastBg;
  final Color toastText;

  static const light = AppColors(
    olive: Color(0xFF79905B), oliveSoft: Color(0xFFE4EAD5),
    oliveText: Color(0xFF58693F),
    rose: Color(0xFFC77B8E), roseSoft: Color(0xFFF6E2E6),
    teal: Color(0xFF559487), tealSoft: Color(0xFFDEEBE6),
    violet: Color(0xFF8B7DB0), violetSoft: Color(0xFFE9E4F2),
    gold: Color(0xFFD9A441), goldSoft: Color(0xFFF6EBCE),
    goldTextOnSoft: Color(0xFF83600F),
    inkFaint: Color(0xFF7E6F55),
    toastBg: Color(0xF0322A1C),
    toastText: Color(0xFFFBF2E3),
  );

  static const dark = AppColors(
    olive: Color(0xFF9CB37E), oliveSoft: Color(0xFF2C3421),
    oliveText: Color(0xFF9CB37E),
    rose: Color(0xFFD892A4), roseSoft: Color(0xFF3A282E),
    teal: Color(0xFF74AC9E), tealSoft: Color(0xFF1F302C),
    violet: Color(0xFFA99BCB), violetSoft: Color(0xFF2E2A3D),
    gold: Color(0xFFE0B45E), goldSoft: Color(0xFF39301A),
    goldTextOnSoft: Color(0xFFE0B45E),
    inkFaint: Color(0xFF97896E),
    toastBg: Color(0xF0322A1C),
    toastText: Color(0xFFFBF2E3),
  );

  @override
  AppColors copyWith({Color? olive, Color? oliveSoft, Color? oliveText, Color? rose, Color? roseSoft,
      Color? teal, Color? tealSoft, Color? violet, Color? violetSoft,
      Color? gold, Color? goldSoft, Color? goldTextOnSoft, Color? inkFaint,
      Color? toastBg, Color? toastText}) {
    return AppColors(
      olive: olive ?? this.olive, oliveSoft: oliveSoft ?? this.oliveSoft,
      oliveText: oliveText ?? this.oliveText,
      rose: rose ?? this.rose, roseSoft: roseSoft ?? this.roseSoft,
      teal: teal ?? this.teal, tealSoft: tealSoft ?? this.tealSoft,
      violet: violet ?? this.violet, violetSoft: violetSoft ?? this.violetSoft,
      gold: gold ?? this.gold, goldSoft: goldSoft ?? this.goldSoft,
      goldTextOnSoft: goldTextOnSoft ?? this.goldTextOnSoft,
      inkFaint: inkFaint ?? this.inkFaint,
      toastBg: toastBg ?? this.toastBg, toastText: toastText ?? this.toastText,
    );
  }

  @override
  AppColors lerp(ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) return this;
    return AppColors(
      olive: Color.lerp(olive, other.olive, t)!,
      oliveSoft: Color.lerp(oliveSoft, other.oliveSoft, t)!,
      oliveText: Color.lerp(oliveText, other.oliveText, t)!,
      rose: Color.lerp(rose, other.rose, t)!,
      roseSoft: Color.lerp(roseSoft, other.roseSoft, t)!,
      teal: Color.lerp(teal, other.teal, t)!,
      tealSoft: Color.lerp(tealSoft, other.tealSoft, t)!,
      violet: Color.lerp(violet, other.violet, t)!,
      violetSoft: Color.lerp(violetSoft, other.violetSoft, t)!,
      gold: Color.lerp(gold, other.gold, t)!,
      goldSoft: Color.lerp(goldSoft, other.goldSoft, t)!,
      goldTextOnSoft: Color.lerp(goldTextOnSoft, other.goldTextOnSoft, t)!,
      inkFaint: Color.lerp(inkFaint, other.inkFaint, t)!,
      toastBg: Color.lerp(toastBg, other.toastBg, t)!,
      toastText: Color.lerp(toastText, other.toastText, t)!,
    );
  }
}

/// 按 colorKey 取分类色（strong/soft 色对）。
({Color strong, Color soft}) categoryColor(AppColors c, String key) {
  switch (key) {
    case 'olive':
      return (strong: c.olive, soft: c.oliveSoft);
    case 'rose':
      return (strong: c.rose, soft: c.roseSoft);
    case 'teal':
      return (strong: c.teal, soft: c.tealSoft);
    case 'violet':
      return (strong: c.violet, soft: c.violetSoft);
    case 'gold':
      return (strong: c.goldTextOnSoft, soft: c.goldSoft);
    case 'accent':
    default:
      // accent 系强调文字色取 v2.1 accent-deep，与原型 t-org 一致
      return (strong: const Color(0xFFA95117), soft: const Color(0xFFF8E4CF));
  }
}

/// 奶油暖盘主题（design-system material3.light_scheme / dark_scheme 逐项落地）。
class AppTheme {
  AppTheme._();

  static const pagePadding = 20.0;
  static const radiusLg = 24.0;
  static const radiusMd = 16.0;

  static ColorScheme get _light => const ColorScheme(
        brightness: Brightness.light,
        primary: Color(0xFFDE7931), onPrimary: Color(0xFF3A2008),
        primaryContainer: Color(0xFFF8E4CF), onPrimaryContainer: Color(0xFFA95117),
        secondary: Color(0xFF559487), onSecondary: Color(0xFFFFFFFF),
        tertiary: Color(0xFF8B7DB0), onTertiary: Color(0xFFFFFFFF),
        error: Color(0xFFCB5840), onError: Color(0xFFFFFFFF),
        errorContainer: Color(0xFFF8E0D8), onErrorContainer: Color(0xFFB03C24),
        surface: Color(0xFFFBF4E8), onSurface: Color(0xFF3D352A),
        onSurfaceVariant: Color(0xFF6E6250),
        surfaceContainerHighest: Color(0xFFF3E9D6),
        surfaceContainerLowest: Color(0xFFFFFCF5),
        outline: Color(0xFFEBDEC7), outlineVariant: Color(0xFFF0E6D3),
      );

  static ColorScheme get _dark => const ColorScheme(
        brightness: Brightness.dark,
        primary: Color(0xFFE08A45), onPrimary: Color(0xFF2A1503),
        primaryContainer: Color(0xFF3D2D1B), onPrimaryContainer: Color(0xFFEF9E5D),
        secondary: Color(0xFF74AC9E), onSecondary: Color(0xFF10201C),
        tertiary: Color(0xFFA99BCB), onTertiary: Color(0xFF1E1930),
        error: Color(0xFFE07A5F), onError: Color(0xFF2A130B),
        errorContainer: Color(0xFF3D241B), onErrorContainer: Color(0xFFE07A5F),
        surface: Color(0xFF1C1712), onSurface: Color(0xFFF0E7D6),
        onSurfaceVariant: Color(0xFFBDB09A),
        surfaceContainerHighest: Color(0xFF322A20),
        surfaceContainerLowest: Color(0xFF262019),
        outline: Color(0xFF41382A), outlineVariant: Color(0xFF37301F),
      );

  static ThemeData light() => _build(Brightness.light, AppColors.light);
  static ThemeData dark() => _build(Brightness.dark, AppColors.dark);

  static ThemeData _build(Brightness brightness, AppColors colors) {
    final scheme = brightness == Brightness.light ? _light : _dark;
    final base = ThemeData(useMaterial3: true, colorScheme: scheme);
    return base.copyWith(
      scaffoldBackgroundColor: scheme.surface,
      extensions: [colors],
      // 文字选区/光标/拖拽把手用品牌陶土橙（selection-color 惯例）
      textSelectionTheme: TextSelectionThemeData(
        selectionColor: scheme.primary.withValues(alpha: 0.3),
        cursorColor: scheme.primary,
        selectionHandleColor: scheme.primary,
      ),
      textTheme: numericOf(base.textTheme.apply(
        bodyColor: scheme.onSurface,
        displayColor: scheme.onSurface,
      )),
      // 桌面/web 零转场，Android/iOS 原生转场（web-page-transitions 惯例）
      pageTransitionsTheme: PageTransitionsTheme(
        builders: {
          TargetPlatform.android: kIsWeb
              ? const _NoPageTransitionsBuilder()
              : const ZoomPageTransitionsBuilder(),
          TargetPlatform.iOS: kIsWeb
              ? const _NoPageTransitionsBuilder()
              : const CupertinoPageTransitionsBuilder(),
          TargetPlatform.windows: const _NoPageTransitionsBuilder(),
          TargetPlatform.macOS: const _NoPageTransitionsBuilder(),
          TargetPlatform.linux: const _NoPageTransitionsBuilder(),
          TargetPlatform.fuchsia: const _NoPageTransitionsBuilder(),
        },
      ),
      // 移动端滚动条：3px 圆角细条，outline 色（scrollbars 惯例）
      scrollbarTheme: const ScrollbarThemeData(
        thickness: WidgetStatePropertyAll(3),
        radius: Radius.circular(3),
      ),
      cardTheme: CardThemeData(
        color: scheme.surfaceContainerLowest,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusLg),
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(50),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(50),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
          side: BorderSide(color: scheme.outline),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerLowest,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.primary, width: 1.4),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
        side: BorderSide(color: scheme.outline),
        backgroundColor: scheme.surfaceContainerLowest,
        labelStyle: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: colors.toastBg,
        contentTextStyle: TextStyle(color: colors.toastText, fontSize: 13.5, fontWeight: FontWeight.w600),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainerLowest,
        modalBackgroundColor: scheme.surfaceContainerLowest,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        showDragHandle: true,
      ),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant, thickness: 1),
    );
  }
}

/// 桌面与 web 关闭手机转场（design-system animation：移动端保留原生转场）。
class _NoPageTransitionsBuilder extends PageTransitionsBuilder {
  const _NoPageTransitionsBuilder();

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Duration get reverseTransitionDuration => Duration.zero;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return child;
  }
}

/// 移动端也显示滚动条（design-system responsive：让用户知道滚到哪里）。
class AlwaysScrollbarBehavior extends MaterialScrollBehavior {
  const AlwaysScrollbarBehavior();

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) {
    return Scrollbar(controller: details.controller, child: child);
  }
}

/// 衬线数字风格（design-system typography.numeric：Fraunces 缺省回退 serif）。
/// 统计/天数等衬线数字启用等宽数字，变化时不左右抖动（tabular-figures 惯例）。
TextTheme numericOf(TextTheme base) {
  const family = ['Fraunces', 'serif'];
  TextStyle f(TextStyle? s) => (s ?? const TextStyle()).copyWith(
        fontFamilyFallback: family,
        fontFeatures: const [FontFeature.tabularFigures()],
      );
  return base.copyWith(
    displayLarge: f(base.displayLarge), displayMedium: f(base.displayMedium),
    displaySmall: f(base.displaySmall), headlineLarge: f(base.headlineLarge),
    headlineMedium: f(base.headlineMedium), headlineSmall: f(base.headlineSmall),
    titleLarge: f(base.titleLarge),
  );
}
