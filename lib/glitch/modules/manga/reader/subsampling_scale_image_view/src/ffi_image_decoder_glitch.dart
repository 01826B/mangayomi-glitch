part of '../../../../../../modules/manga/reader/subsampling_scale_image_view/src/ffi_image_decoder.dart';

extension FfiImageDecoderQueueGlitch on FfiImageDecoder {
  bool cancelQueuedGlitch(Object token) {
    final before = _queue.length;
    cancel(token);
    return _queue.length != before;
  }
}
