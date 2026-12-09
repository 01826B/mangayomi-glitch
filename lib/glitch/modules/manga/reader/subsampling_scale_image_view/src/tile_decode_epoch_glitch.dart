import '../../../../../../modules/manga/reader/subsampling_scale_image_view/src/ffi_image_decoder.dart';

mixin TileDecodeEpochGlitch {
  int _decodeEpoch = 0;

  int beginDecodeGlitch() => ++_decodeEpoch;
  void invalidateDecodeGlitch() => _decodeEpoch++;
  bool isCurrentDecodeGlitch(int epoch) => epoch == _decodeEpoch;

  bool cancelQueuedDecodeGlitch() {
    final dropped = ffiImageDecoder.cancelQueuedGlitch(this);
    if (dropped) invalidateDecodeGlitch();
    return dropped;
  }
}
