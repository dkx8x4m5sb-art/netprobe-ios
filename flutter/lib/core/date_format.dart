String _two(int n) => n.toString().padLeft(2, '0');

/// `2026-12-17 10:03:22`（本地时区）
String formatDateTime(DateTime dt) {
  final l = dt.toLocal();
  return '${l.year}-${_two(l.month)}-${_two(l.day)} '
      '${_two(l.hour)}:${_two(l.minute)}:${_two(l.second)}';
}

/// `12-17 10:03`
String formatDateShort(DateTime dt) {
  final l = dt.toLocal();
  return '${_two(l.month)}-${_two(l.day)} ${_two(l.hour)}:${_two(l.minute)}';
}
