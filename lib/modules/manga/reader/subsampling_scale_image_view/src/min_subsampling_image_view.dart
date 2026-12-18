import 'package:mangayomi/glitch/modules/manga/reader/unfolded_margin_glitch.dart'; // GLITCH
import 'package:mangayomi/glitch/utils/rgba_image_glitch.dart'; // GLITCH
import 'package:mangayomi/glitch/modules/manga/reader/decoded_page_cache_glitch.dart'; // GLITCH
import 'package:mangayomi/modules/widgets/custom_extended_image_provider.dart'; // GLITCH
import 'package:mangayomi/glitch/modules/manga/reader/subsampling_scale_image_view/src/source_rect_image_glitch.dart'; // GLITCH
import '../../../../../glitch/modules/manga/reader/subsampling_scale_image_view/src/webtoon_decode_cap_glitch.dart'; // GLITCH
import 'package:mangayomi/glitch/modules/manga/reader/fit_resize_glitch.dart'; // GLITCH
import 'dart:async';
import 'dart:ffi';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/modules/manga/reader/u_chap_data_preload.dart';
import 'package:mangayomi/modules/manga/reader/widgets/reader_page_states.dart';
import 'package:mangayomi/providers/reader_state_provider.dart';
import 'package:mangayomi/modules/more/settings/reader/reader_screen.dart';
import 'package:mangayomi/utils/extensions/build_context_extensions.dart';
import 'package:mangayomi/utils/extensions/others.dart';
import 'package:mangayomi/modules/manga/reader/subsampling_scale_image_view/subsampling_scale_image_view.dart';

part '../../../../../glitch/modules/manga/reader/subsampling_scale_image_view/src/min_subsampling_image_view_glitch.dart'; // GLITCH

class MinSubsamplingImage extends ConsumerStatefulWidget {
  final Object? imageIdentityGlitch; // GLITCH
  final UChapDataPreload data;
  final BoxFit fit;
  final Color? color;
  final BlendMode? colorBlendMode;
  final bool cropBorders;
  final bool isHorizontal;
  final Function(bool) failedToLoadImage;

  final Widget? Function(SubsamplingImageState)? loadStateChanged;
  final int rotation;
  final Function(double width, double height)? onImageLoaded;

  const MinSubsamplingImage({
    super.key,
    this.imageIdentityGlitch, // GLITCH
    required this.data,
    required this.fit,
    this.color,
    this.colorBlendMode,
    required this.cropBorders,
    required this.isHorizontal,
    required this.failedToLoadImage,
    this.loadStateChanged,
    this.rotation = 0,
    this.onImageLoaded,
  });

  @override
  ConsumerState<MinSubsamplingImage> createState() =>
      _MinSubsamplingImageState();
}

class _MinSubsamplingImageState extends ConsumerState<MinSubsamplingImage> {
  ui.Image? _uiImage;
  Rect? _uiRectGlitch; // GLITCH
  bool _isLoading = true;
  bool _hasError = false;
  ImageStreamListener? _streamListener;
  ImageStream? _imageStream;
  ImageChunkEvent? _loadingProgress;

  @override
  void initState() {
    super.initState();
    if (widget.data.decodedImage != null) {
      _uiImage = widget.data.decodedImage!.clone();
      _uiRectGlitch = decodedSourceRectGlitch[widget.data]; // GLITCH
      _isLoading = false;
      _hasError = false;
    } else {
      _loadImage();
    }
  }

  @override
  void didUpdateWidget(MinSubsamplingImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final bool dataChanged = widget.data != oldWidget.data;
    if (dataChanged) {
      _cleanStream();
      ffiImageDecoder.cancel(this);
      if (_keepsImageGlitch(oldWidget)) return _reloadKeepingImageGlitch(); // GLITCH
      _uiImage?.dispose();
      _uiImage = null;
      if (widget.data.decodedImage != null) {
        _uiImage = widget.data.decodedImage!.clone();
        _uiRectGlitch = decodedSourceRectGlitch[widget.data]; // GLITCH
        _isLoading = false;
        _hasError = false;
        return;
      }
      _loadImage(refresh: false);
      return;
    }
    if (widget.cropBorders != oldWidget.cropBorders) {
      _loadImage(refresh: true, evictCache: false);
      return;
    }
    final bool imageLoaded =
        _uiImage == null && widget.data.decodedImage != null;
    if (imageLoaded) {
      _uiImage?.dispose();
      _uiImage = widget.data.decodedImage!.clone();
      _uiRectGlitch = decodedSourceRectGlitch[widget.data]; // GLITCH
      _isLoading = false;
      _hasError = false;
      return;
    }
  }

  @override
  void dispose() {
    _cleanStream();
    ffiImageDecoder.cancel(this);
    _uiImage?.dispose();
    super.dispose();
  }

  void _cleanStream() {
    if (_streamListener != null && _imageStream != null) {
      _imageStream!.removeListener(_streamListener!);
    }
    _streamListener = null;
    _imageStream = null;
  }

  Future<void> _loadImage({
    bool refresh = false,
    bool evictCache = false,
  }) async {
    _cleanStream();
    ffiImageDecoder.cancel(this);

    if (evictCache) {
      widget.data.decodedImage?.dispose();
      widget.data.decodedImage = null;
      widget.data.resolvedFilePath = null;
      _uiImage?.dispose();
      _uiImage = null;
      try {
        final provider = capWebtoonProviderGlitch(context, widget.data.getImageProvider(ref, true), fitHeight: widget.isHorizontal, sourceRect: widget.data.srcRect); // GLITCH
        await provider.evict();
      } catch (_) {}
    } else if (refresh) {
      widget.data.decodedImage?.dispose();
      widget.data.decodedImage = null;
    }

    if (widget.data.decodedImage != null && !refresh && !evictCache) {
      if (_uiImage == null) _uiRectGlitch = decodedSourceRectGlitch[widget.data]; // GLITCH
      _uiImage ??= widget.data.decodedImage!.clone();
      if (mounted) {
        setState(() {
          _isLoading = false;
          _hasError = false;
          _loadingProgress = null;
        });
        widget.failedToLoadImage(false);
      }
      return;
    }
    if (mounted) {
      setState(() {
        _isLoading = true;
        _hasError = false;
        _loadingProgress = null;
      });
    }

    return _loadImageTailGlitch(); // GLITCH
    // ignore: dead_code
    final String? path =
        widget.data.resolvedFilePath ?? await widget.data.getLocalFilePath;
    if (path != null) {
      widget.data.resolvedFilePath = path;
    }
    // A slice of a page is decoded on its own, from the file.
    if (path != null && (widget.cropBorders || widget.data.srcRect != null)) {
      await _loadFromPath(path);
    } else {
      final provider = widget.data.getImageProvider(ref, true);
      _imageStream = provider.resolve(ImageConfiguration.empty);
      _streamListener = ImageStreamListener(
        (info, syncCall) async {
          _cleanStream();
          final cachedPath =
              widget.data.resolvedFilePath ??
              await widget.data.getLocalFilePath;
          if (cachedPath != null) {
            widget.data.resolvedFilePath = cachedPath;
          }
          if (widget.cropBorders || widget.data.srcRect != null) {
            if (cachedPath != null) {
              await _loadFromPath(cachedPath);
              return;
            }
          }
          if (mounted) {
            widget.data.loadedWidth = info.image.width.toDouble();
            widget.data.loadedHeight = info.image.height.toDouble();
            widget.data.decodedImage?.dispose();
            widget.data.decodedImage = info.image.clone();
            final old = _uiImage;
            setState(() {
              _uiImage = info.image.clone();
              _isLoading = false;
              _loadingProgress = null;
            });
            old?.dispose();
            widget.failedToLoadImage(false);
            widget.onImageLoaded?.call(
              info.image.width.toDouble(),
              info.image.height.toDouble(),
            );
          }
        },
        onChunk: (ImageChunkEvent event) {
          if (mounted) {
            setState(() {
              _loadingProgress = event;
            });
          }
        },
        onError: (err, stack) {
          _cleanStream();
          if (mounted) {
            setState(() {
              _hasError = true;
              _isLoading = false;
              _loadingProgress = null;
            });
            widget.failedToLoadImage(true);
          }
        },
      );
      _imageStream!.addListener(_streamListener!);
    }
  }

  Future<void> _loadFromPath(String path) async {
    return _loadFromPathGlitch(path); // GLITCH
    // ignore: dead_code
    if (!mounted) return;

    try {
      // A slice is a region of the whole image, so its borders are not
      // cropped: cropping needs the whole image to find them.
      final region = widget.data.srcRect;
      final cropBorders = widget.cropBorders && region == null;
      final dims = region != null
          ? [region.width.round(), region.height.round()]
          : await ffiImageDecoder.getImageDimensionsAsync(
              path,
              cropBorders: cropBorders,
              cancelToken: this,
            );

      if (dims == null || dims.length < 2) {
        // If operation was cancelled by a quick toggle, return quietly without error
        return;
      }

      final int croppedWidth = dims[0];
      final int croppedHeight = dims[1];
      final int left = region?.left.round() ?? 0;
      final int top = region?.top.round() ?? 0;

      if (!mounted) return;

      final bool isRotated = widget.rotation == 90 || widget.rotation == 270;
      final double aspect = isRotated
          ? (croppedHeight / croppedWidth)
          : (croppedWidth / croppedHeight);
      double targetWidth;
      double targetHeight;

      if (widget.isHorizontal) {
        final screenHeight =
            MediaQuery.of(context).size.height -
            MediaQuery.of(context).padding.top -
            MediaQuery.of(context).padding.bottom;
        targetHeight = screenHeight;
        targetWidth = screenHeight * aspect;
      } else {
        final screenWidth = MediaQuery.of(context).size.width;
        targetWidth = screenWidth;
        targetHeight = screenWidth / aspect;
      }

      widget.data.loadedWidth = targetWidth;
      widget.data.loadedHeight = targetHeight;

      const int sampleSize = 1;

      final result = await ffiImageDecoder.decodeRegionAsync(
        DecodeParams(
          filePath: path,
          left: left,
          top: top,
          right: left + croppedWidth,
          bottom: top + croppedHeight,
          sampleSize: sampleSize,
          cropBorders: cropBorders,
        ),
        cancelToken: this,
      );

      if (result == null || result.error == 'Cancelled') {
        return;
      }

      if (result.pointerAddress == null || result.error != null) {
        throw Exception(result.error ?? "Failed to decode region");
      }

      final decodedWidth = croppedWidth ~/ sampleSize;
      final decodedHeight = croppedHeight ~/ sampleSize;

      final pointer = Pointer<Uint8>.fromAddress(result.pointerAddress!);
      final bytes = pointer.asTypedList(decodedWidth * decodedHeight * 4);

      final Completer<ui.Image> completer = Completer<ui.Image>();
      try {
        ui.decodeImageFromPixels(
          bytes,
          decodedWidth,
          decodedHeight,
          ui.PixelFormat.rgba8888,
          (ui.Image img) {
            calloc.free(pointer);
            completer.complete(img);
          },
        );
      } catch (e) {
        calloc.free(pointer);
        rethrow;
      }

      final ui.Image img = await completer.future;

      if (mounted) {
        widget.data.resolvedFilePath = path;
        widget.data.decodedImage?.dispose();
        widget.data.decodedImage = img.clone();
        final old = _uiImage;
        setState(() {
          _uiImage = img;
          _isLoading = false;
          _hasError = false;
        });
        old?.dispose();
        widget.failedToLoadImage(false);
        widget.onImageLoaded?.call(
          croppedWidth.toDouble(),
          croppedHeight.toDouble(),
        );
      } else {
        img.dispose();
      }
    } catch (e) {
      if (e.toString().contains('Cancelled')) return;
      if (mounted) {
        setState(() {
          _hasError = true;
          _isLoading = false;
          _loadingProgress = null;
        });
        widget.failedToLoadImage(true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_uiImage == null && widget.data.decodedImage != null) {
      _uiImage?.dispose();
      _uiImage = widget.data.decodedImage!.clone();
      _uiRectGlitch = decodedSourceRectGlitch[widget.data]; // GLITCH
      _isLoading = false;
      _hasError = false;
    }

    final backgroundColor = ref.watch(backgroundColorStateProvider);
    final subsamplingState = SubsamplingImageState(
      loadState: _isLoading
          ? LoadState.loading
          : _hasError
          ? LoadState.failed
          : LoadState.completed,
      loadingProgress: _loadingProgress,
      reLoadCallback: () {
        widget.failedToLoadImage(false);
        _loadImage(refresh: true, evictCache: true);
      },
    );

    if (widget.loadStateChanged != null && _uiImage == null) { // GLITCH
      final customWidget = widget.loadStateChanged!(subsamplingState);
      if (customWidget != null) return customWidget;
    }

    final hasDimensions =
        widget.data.loadedHeight != null &&
        widget.data.loadedWidth != null &&
        widget.data.loadedWidth! > 0 &&
        widget.data.loadedHeight! > 0;

    final placeholderHeight = hasDimensions
        ? (widget.isHorizontal
              ? context.height(0.8)
              : UnfoldedPageGlitch.widthOf(context) * // GLITCH
                    (widget.data.loadedHeight! / widget.data.loadedWidth!))
        : context.height(0.8);
    final placeholderWidth = widget.isHorizontal
        ? (hasDimensions
              ? context.height(0.8) *
                    (widget.data.loadedWidth! / widget.data.loadedHeight!)
              : (widget.data.loadedWidth ?? context.width(0.8)))
        : double.infinity;

    if (_isLoading && _uiImage == null) {
      final double progress = _loadingProgress?.expectedTotalBytes != null
          ? _loadingProgress!.cumulativeBytesLoaded /
                _loadingProgress!.expectedTotalBytes!
          : 0;
      return Container(
        color: getBackgroundColor(backgroundColor),
        height: placeholderHeight,
        width: placeholderWidth,
        child: ReaderPageLoading(progress: progress),
      );
    }

    if (_uiImage == null) { // GLITCH
      return Container(
        color: getBackgroundColor(backgroundColor),
        height: placeholderHeight,
        width: placeholderWidth,
        child: ReaderPageError(
          onRetry: () {
            widget.failedToLoadImage(false);
            _loadImage(refresh: true, evictCache: true);
          },
        ),
      );
    }

    if (_uiRectGlitch != null) return _sourceRectImageGlitch(); // GLITCH
    final Widget rawImage = RawImage(
      image: _uiImage,
      fit: widget.fit,
      color: widget.color,
      colorBlendMode: widget.colorBlendMode,
      filterQuality: FilterQuality.medium,
    );

    if (widget.rotation != 0) {
      final quarterTurns = (widget.rotation ~/ 90) % 4;
      if (quarterTurns != 0) {
        return RotatedBox(quarterTurns: quarterTurns, child: rawImage);
      }
    }

    return rawImage;
  }
}
