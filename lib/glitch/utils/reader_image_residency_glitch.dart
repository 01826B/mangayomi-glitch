import 'package:flutter/painting.dart';

final _readerImageKeys = Expando<Set<Object>>();
final _readerImageOwners = Expando<WeakReference<Object>>();

extension ReaderImageResidencyGlitch<T extends Object> on ImageProvider<T> {
  ImageProvider<T> retainReaderImageGlitch(Object owner) {
    final keys = _readerImageKeys[owner] ??= <Object>{};
    _readerImageOwners[this] = WeakReference(owner);
    obtainKey(ImageConfiguration.empty).then<void>((key) {
      if (identical(_readerImageKeys[owner], keys)) {
        keys.add(key);
      } else {
        PaintingBinding.instance.imageCache.evict(key, includeLive: false);
      }
    }, onError: (Object error, StackTrace stack) {});
    return this;
  }

  ImageProvider<T> inheritReaderImageGlitch(ImageProvider source) {
    final owner = _readerImageOwners[source]?.target;
    return owner == null ? this : retainReaderImageGlitch(owner);
  }
}

void releaseReaderImagesGlitch(Object owner) {
  final keys = _readerImageKeys[owner];
  _readerImageKeys[owner] = null;
  if (keys == null) return;
  for (final key in keys) {
    PaintingBinding.instance.imageCache.evict(key, includeLive: false);
  }
  keys.clear();
}
