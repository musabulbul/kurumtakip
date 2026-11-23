import 'package:flutter/material.dart';

/// Spacing scale. Use these instead of ad-hoc paddings.
abstract final class AppSpacing {
  static const xs = 4.0, sm = 8.0, md = 12.0, lg = 16.0, xl = 24.0, xxl = 32.0;
}

/// Corner radius scale.
abstract final class AppRadius {
  static const sm = 8.0, md = 12.0, lg = 16.0, xl = 24.0;
}

/// Semantic status colours that follow light/dark mode. Use these instead of
/// Colors.green/red/orange/blue so states look the same on every screen.
@immutable
class AppStatusColors extends ThemeExtension<AppStatusColors> {
  const AppStatusColors({
    required this.success,
    required this.onSuccess,
    required this.successContainer,
    required this.onSuccessContainer,
    required this.warning,
    required this.onWarning,
    required this.warningContainer,
    required this.onWarningContainer,
    required this.info,
    required this.onInfo,
    required this.infoContainer,
    required this.onInfoContainer,
  });

  final Color success, onSuccess, successContainer, onSuccessContainer;
  final Color warning, onWarning, warningContainer, onWarningContainer;
  final Color info, onInfo, infoContainer, onInfoContainer;

  static const light = AppStatusColors(
    success: Color(0xFF2E7D32),
    onSuccess: Colors.white,
    successContainer: Color(0xFFDCF5DE),
    onSuccessContainer: Color(0xFF0B3D10),
    warning: Color(0xFFB45309),
    onWarning: Colors.white,
    warningContainer: Color(0xFFFFEBCC),
    onWarningContainer: Color(0xFF4A2300),
    info: Color(0xFF1D5FA8),
    onInfo: Colors.white,
    infoContainer: Color(0xFFDCEBFF),
    onInfoContainer: Color(0xFF0A2A4F),
  );

  static const dark = AppStatusColors(
    success: Color(0xFF7FD487),
    onSuccess: Color(0xFF0B3D10),
    successContainer: Color(0xFF1D4D22),
    onSuccessContainer: Color(0xFFDCF5DE),
    warning: Color(0xFFFFB866),
    onWarning: Color(0xFF4A2300),
    warningContainer: Color(0xFF5C3300),
    onWarningContainer: Color(0xFFFFEBCC),
    info: Color(0xFF9CC7FF),
    onInfo: Color(0xFF0A2A4F),
    infoContainer: Color(0xFF16406F),
    onInfoContainer: Color(0xFFDCEBFF),
  );

  @override
  AppStatusColors copyWith() => this;

  @override
  AppStatusColors lerp(ThemeExtension<AppStatusColors>? other, double t) {
    if (other is! AppStatusColors) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppStatusColors(
      success: l(success, other.success),
      onSuccess: l(onSuccess, other.onSuccess),
      successContainer: l(successContainer, other.successContainer),
      onSuccessContainer: l(onSuccessContainer, other.onSuccessContainer),
      warning: l(warning, other.warning),
      onWarning: l(onWarning, other.onWarning),
      warningContainer: l(warningContainer, other.warningContainer),
      onWarningContainer: l(onWarningContainer, other.onWarningContainer),
      info: l(info, other.info),
      onInfo: l(onInfo, other.onInfo),
      infoContainer: l(infoContainer, other.infoContainer),
      onInfoContainer: l(onInfoContainer, other.onInfoContainer),
    );
  }
}

extension AppThemeContext on BuildContext {
  ThemeData get theme => Theme.of(this);
  ColorScheme get colors => Theme.of(this).colorScheme;
  TextTheme get textStyles => Theme.of(this).textTheme;
  AppStatusColors get status =>
      Theme.of(this).extension<AppStatusColors>() ??
      (Theme.of(this).brightness == Brightness.dark
          ? AppStatusColors.dark
          : AppStatusColors.light);
}
