/// Parses a sleep timer duration in minutes (1–720).
int? parseSleepTimerMinutes(String value) {
  final minutes = int.tryParse(value.trim());
  if (minutes == null || minutes < 1 || minutes > 720) return null;
  return minutes;
}
