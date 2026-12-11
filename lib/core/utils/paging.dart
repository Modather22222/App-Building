/// Shared keyset boundary helper: the "last" row of a newest-first list,
/// ordered by (created_at, id) descending on both sides of the wire.
T? oldestByCreatedAt<T>(
  Iterable<T> items,
  DateTime Function(T) createdAt,
  String Function(T) id,
) {
  T? oldest;
  for (final item in items) {
    if (oldest == null) {
      oldest = item;
      continue;
    }
    final byDate = createdAt(item).compareTo(createdAt(oldest));
    if (byDate < 0 ||
        (byDate == 0 && id(item).compareTo(id(oldest)) < 0)) {
      oldest = item;
    }
  }
  return oldest;
}
