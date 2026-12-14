import 'dart:math' as math;

/// Formatting and geometry helpers for wallpaper presentation and safe overscan math.
class ImageUtils {
  const ImageUtils._();

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB'];
    final exp = (math.log(bytes) / math.log(1024)).floor().clamp(0, units.length - 1);
    final value = bytes / math.pow(1024, exp);
    return '${value.toStringAsFixed(exp >= 2 ? 1 : 0)} ${units[exp]}';
  }

  /// Softly saturates normalized input into [-1, 1] without abrupt clipping.
  static double softClamp(double value) {
    final ex = math.exp(2.0 * value.clamp(-4.0, 4.0));
    return (ex - 1.0) / (ex + 1.0);
  }

  /// Exact geometric overscan scale ensuring UV coordinates stay strictly within
  /// [0, 1] even under maximum diagonal corner shifts.
  static double safeOverscanScale(double maxShiftUv) {
    final clamped = maxShiftUv.abs().clamp(0.0, 0.24);
    return (1.0 / (1.0 - 2.08 * clamped)) + 0.015;
  }
}
