part of '../../../../../../modules/manga/reader/subsampling_scale_image_view/src/subsampling_scale_image_view.dart';

extension _RetainedImageGlitch on _SubsamplingScaleImageViewState {
  void _retainImageGlitch(SubsamplingScaleImageView oldWidget) {
    _resizeTimer?.cancel();
    _resolvedFilePath = null;
    final retain =
        widget.imageIdentityGlitch != null &&
        widget.imageIdentityGlitch == oldWidget.imageIdentityGlitch;
    if (retain && _isInitialized && _loadState == LoadState.completed) {
      _releaseRetainedImageGlitch();
      _retainedImageGlitch = SubsamplingImageRenderWidget(
        tilingEngine: _tilingEngine,
        scale: _scale,
        vTranslate: _vTranslate,
        rotation: oldWidget.rotation,
        sWidth: _sWidth,
        sHeight: _sHeight,
        showDebug: false,
        color: oldWidget.color,
        colorBlendMode: oldWidget.colorBlendMode,
        filterQuality: oldWidget.filterQuality,
        preferredSize: _viewSize,
      );
      _tilingEngine = TilingEngine();
    } else if (!retain) {
      _releaseRetainedImageGlitch();
    }
  }

  void _releaseRetainedImageGlitch() {
    final retained = _retainedImageGlitch;
    _retainedImageGlitch = null;
    if (retained != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => retained.tilingEngine.dispose(),
      );
    }
  }

  Widget? _retainedImageWidgetGlitch() {
    final retained = _retainedImageGlitch;
    return retained == null ? null : ClipRect(child: retained);
  }
}
