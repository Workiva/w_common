import 'dart:async';

import 'package:w_common/src/common/cache/cache.dart';

/// Maintains the number of references to an instance of a cache value.
///
/// Each [Cache.get] or [Cache.getAsync] adds a reference and each
/// [Cache.release] removes one. A get that completes with an error holds no
/// reference: the [Cache] evicts the failed entry and its reference count is
/// discarded, so it should not be released.
class ReferenceCountingStrategy<TIdentifier, TValue>
    extends CachingStrategy<TIdentifier, TValue> {
  Map<TIdentifier, int> _count = <TIdentifier, int>{};

  int? referenceCount(TIdentifier id) {
    return _count[id];
  }

  @override
  Future<Null> onDidRelease(
      TIdentifier id, TValue value, Future<Null> remove(TIdentifier id)) async {
    if (!_count.containsKey(id)) {
      return null;
    }

    if (referenceCount(id) == 0) {
      await remove(id);
    }
  }

  @override
  void onWillGet(TIdentifier id) {
    _count[id] = _count.putIfAbsent(id, () => 0) + 1;
  }

  @override
  void onWillRelease(TIdentifier id) {
    final count = _count[id];
    if (count != null && count > 0) {
      _count[id] = count - 1;
    }
  }

  @override
  void onWillRemove(TIdentifier id) {
    // Cleared here rather than in onDidRemove, which runs only after the
    // removed value resolves: by then a subsequent get may have started
    // counting references to a new value, and failed entries never reach
    // onDidRemove at all.
    _count.remove(id);
  }
}
