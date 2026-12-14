import 'dart:async';

import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/modules/manga/reader/mixins/reader_memory_management.dart';
import 'package:mangayomi/modules/manga/reader/u_chap_data_preload.dart';
import 'package:mangayomi/services/reader/tall_image_slices.dart';
import 'package:mangayomi/providers/reader_state_provider.dart';
import 'package:mangayomi/modules/widgets/custom_extended_image_provider.dart';
import 'package:mangayomi/utils/extensions/others.dart';

/// Handles background chapter preloading, evicted archive page reloading,
/// ordered image prefetching, and wide-page splitting for the manga reader.
mixin ReaderPrefetchMixin<T extends ConsumerStatefulWidget>
    on ConsumerState<T>, ReaderMemoryManagement {
  int _prefetchSessionId = 0;
  Timer? evictionAndPrefetchDebounce;

  int? get currentPrefetchPageViewIndex;
  bool get isReverseHorizontalForPrefetch;
  bool get isDoublePageActiveForPrefetch;
  int pageViewToActualIndexSyncForPrefetch(int pageViewIndex);

  /// Called once [count] pages were put before the one being read, so it
  /// can be kept in view.
  void onPagesInsertedBeforeCurrent(int count);

  void disposePrefetchMixin() {
    evictionAndPrefetchDebounce?.cancel();
  }

  /// Brings the next pages' files to the disk cache, in reading order, and
  /// notes each page's file path.
  ///
  /// Nothing is decoded here: a page decodes once its widget is built, which
  /// the paged view does for the page on either side of the one read.
  Future<void> prefetchPagesInOrder() async {
    final sessionId = ++_prefetchSessionId;
    if (pages.isEmpty) return;
    final actualIdx = pageViewToActualIndexSyncForPrefetch(
      currentPrefetchPageViewIndex ?? 0,
    );
    final startIdx = actualIdx.clamp(0, pages.length - 1);

    final preloadAmount = ref.read(pagePreloadAmountStateProvider);
    final forwardLimit = (startIdx + preloadAmount).clamp(0, pages.length - 1);
    final backwardLimit = (startIdx - 2).clamp(0, pages.length - 1);

    final indices = [
      for (var i = startIdx; i <= forwardLimit; i++) i,
      for (var i = startIdx - 1; i >= backwardLimit; i--) i,
    ];

    final queue = List<int>.from(indices);

    Future<void> worker() async {
      while (queue.isNotEmpty) {
        if (sessionId != _prefetchSessionId || !mounted) return;
        final i = queue.removeAt(0);
        if (i >= pages.length) continue;
        final page = pages[i];
        try {
          if (page.resolvedFilePath == null) {
            final path = await page.getLocalFilePath;
            if (path != null) {
              page.resolvedFilePath = path;
            }
          }

          final provider = page.getImageProvider(ref, true);
          if (provider is CustomExtendedNetworkImageProvider) {
            await provider.getNetworkImageData();
            if (page.resolvedFilePath == null) {
              final path = await page.getLocalFilePath;
              if (path != null) {
                page.resolvedFilePath = path;
              }
            }
          }
        } catch (_) {}
      }
    }

    await Future.wait([worker(), worker(), worker()]);
  }

  void schedulePrefetch() {
    evictionAndPrefetchDebounce?.cancel();
    evictionAndPrefetchDebounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) prefetchPagesInOrder();
    });
  }

  void splitWidePage(int index, double width, double height) {
    if (index < 0 || index >= pages.length) return;
    final page = pages[index];
    if (page.srcRect != null) return;
    if (isDoublePageActiveForPrefetch) return;

    final isRTL = isReverseHorizontalForPrefetch;
    final dualPageInvert = ref.read(dualPageInvertStateProvider);
    final shouldInvert = isRTL ^ dualPageInvert;
    final halfWidth = width / 2;

    final Rect firstRect;
    final Rect secondRect;

    if (shouldInvert) {
      firstRect = Rect.fromLTWH(halfWidth, 0, halfWidth, height);
      secondRect = Rect.fromLTWH(0, 0, halfWidth, height);
    } else {
      firstRect = Rect.fromLTWH(0, 0, halfWidth, height);
      secondRect = Rect.fromLTWH(halfWidth, 0, halfWidth, height);
    }

    final page1 =
        UChapDataPreload(
            page.chapter,
            page.directory,
            page.pageUrl,
            page.isLocale,
            page.archiveImage,
            page.index,
            page.chapterUrlModel,
            page.pageIndex,
            srcRect: firstRect,
            localImagePath: page.localImagePath,
          )
          ..loadedWidth = halfWidth
          ..loadedHeight = height;

    final page2 =
        UChapDataPreload(
            page.chapter,
            page.directory,
            page.pageUrl,
            page.isLocale,
            page.archiveImage,
            page.index,
            page.chapterUrlModel,
            page.pageIndex,
            srcRect: secondRect,
            localImagePath: page.localImagePath,
          )
          ..loadedWidth = halfWidth
          ..loadedHeight = height;

    // The page before the one read is built, and so split, ahead of time:
    // the one read is then one further on.
    final current = currentPrefetchPageViewIndex;
    setState(() {
      preloadManager.replacePage(index, [page1, page2]);
    });
    if (current != null && index < current) onPagesInsertedBeforeCurrent(1);
  }

  /// Replaces a very tall page, read top to bottom, with slices of it: see
  /// [tallImageSlices].
  void splitTallPage(int index, double width, double height) {
    if (index < 0 || index >= pages.length) return;
    final page = pages[index];
    if (page.srcRect != null) return;
    final slices = tallImageSlices(width, height);
    if (slices.isEmpty) return;
    final parts = [
      for (final slice in slices)
        UChapDataPreload(
            page.chapter,
            page.directory,
            page.pageUrl,
            page.isLocale,
            page.archiveImage,
            page.index,
            page.chapterUrlModel,
            page.pageIndex,
            srcRect: slice,
            localImagePath: page.localImagePath,
          )
          ..resolvedFilePath = page.resolvedFilePath
          ..loadedWidth = slice.width
          ..loadedHeight = slice.height,
    ];
    setState(() => preloadManager.replacePage(index, parts));
  }
}
