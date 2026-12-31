/// Small formatting helpers shared by the full-screen call and minimized bar.
library;

String formatClock(Duration duration) {
  final total = duration.isNegative ? 0 : duration.inSeconds;
  final minutes = (total ~/ 60).toString().padLeft(2, '0');
  final seconds = (total % 60).toString().padLeft(2, '0');
  return '$minutes:$seconds';
}

String formatSeconds(Duration duration) {
  final ms = duration.inMilliseconds;
  if (ms <= 0) return '0s';
  if (ms < 1000) return '${ms}ms';
  return '${(ms / 1000).toStringAsFixed(1)}s';
}

/// Whole seconds when exact ("12s"), one decimal otherwise ("5.6s").
String formatEstimateSeconds(Duration duration) {
  final ms = duration.inMilliseconds;
  if (ms <= 0) return '0s';
  if (ms % 1000 == 0) return '${ms ~/ 1000}s';
  return '${(ms / 1000).toStringAsFixed(1)}s';
}

String formatWallClock(DateTime at) {
  final h = at.hour.toString().padLeft(2, '0');
  final m = at.minute.toString().padLeft(2, '0');
  final s = at.second.toString().padLeft(2, '0');
  return '$h:$m:$s';
}

String formatDateAndTime(DateTime at) {
  final y = at.year.toString().padLeft(4, '0');
  final mo = at.month.toString().padLeft(2, '0');
  final d = at.day.toString().padLeft(2, '0');
  return '$y-$mo-$d ${formatWallClock(at)}';
}
