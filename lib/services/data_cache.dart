class DataCacheEntry<T> {
  DataCacheEntry.loading(this.future) : value = null, completedAt = null;

  DataCacheEntry.value(this.value)
    : future = null,
      completedAt = DateTime.now();

  Future<T>? future;
  T? value;
  DateTime? completedAt;
}

class DataCache {
  static final Map<String, DataCacheEntry<Object?>> _entries = {};

  static Future<T> read<T>({
    required String key,
    required Future<T> Function() loader,
    Duration? ttl = const Duration(minutes: 2),
  }) async {
    final cached = _entries[key];
    if (cached != null) {
      if (cached.completedAt != null &&
          (ttl == null ||
              DateTime.now().difference(cached.completedAt!) < ttl)) {
        return cached.value as T;
      }
      if (cached.completedAt == null && cached.future != null) {
        return await cached.future as T;
      }
    }

    final future = loader();
    final entry = DataCacheEntry<Object?>.loading(future);
    _entries[key] = entry;
    try {
      final value = await future;
      entry.value = value;
      entry.completedAt = DateTime.now();
      entry.future = null;
      return value;
    } on Object {
      if (identical(_entries[key], entry)) {
        _entries.remove(key);
      }
      rethrow;
    }
  }

  static void invalidate(String key) => _entries.remove(key);

  static void invalidatePrefix(String prefix) {
    _entries.removeWhere((key, _) => key.startsWith(prefix));
  }

  static void clear() => _entries.clear();
}
