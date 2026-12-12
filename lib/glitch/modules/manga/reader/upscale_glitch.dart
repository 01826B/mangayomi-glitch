import 'package:mangayomi/glitch/utils/locale_glitch.dart';
import 'package:shiori/shiori.dart';
import 'package:mangayomi/glitch/modules/manga/reader/crop_rect_glitch.dart';
import 'package:mangayomi/glitch/services/upscale/remote_upscale_glitch.dart';
import 'package:mangayomi/glitch/modules/manga/reader/decoded_page_cache_glitch.dart';
import 'package:mangayomi/glitch/modules/manga/reader/page_translate_overlay_glitch.dart';
import 'package:mangayomi/glitch/modules/manga/reader/upscale_status_glitch.dart';
import 'package:mangayomi/glitch/modules/manga/reader/upscale_options_glitch.dart';

import 'package:mangayomi/glitch/services/download_manager/upscaled_image_glitch.dart';

import 'dart:async';

import 'page_curl_glitch.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/modules/manga/reader/subsampling_scale_image_view/subsampling_scale_image_view.dart';
import 'package:mangayomi/services/reader/u_chap_data_preload.dart';
import 'package:mangayomi/glitch/modules/manga/reader/remote_upscale_glitch.dart';
import 'package:mangayomi/glitch/services/upscale/upscale_engine_glitch.dart';
import 'package:mangayomi/services/http/custom_extended_image_provider.dart';
import 'package:mangayomi/utils/extensions/others.dart';
import 'package:mangayomi/glitch/utils/toast_glitch.dart';
import 'package:mangayomi/glitch/modules/manga/reader/upscale_model_choice_glitch.dart';

import 'package:mangayomi/glitch/services/upscale/upscale_glitch.dart';
export 'package:mangayomi/glitch/services/upscale/upscale_glitch.dart';

String _downloadHint(bool ko) => ko
    ? '업스케일 › 만화 › 모델 다운로드에서 이 모델을 다운로드합니다.'
    : 'Download this model in Upscale › Manga › Model downloads.';

String upscaleProcessorLabelGlitch(UpscaleProcessorGlitch processor, bool ko) =>
    switch (processor) {
      UpscaleProcessorGlitch.off => ko ? '끄기' : 'Off',
      UpscaleProcessorGlitch.device => ko ? '이 기기' : 'This device',
      UpscaleProcessorGlitch.assistant => ko ? '글리치 어시스턴트' : 'Glitch Assistant',
    };

/// Manga upscale rows.
///
/// Without [mangaId] these are the global rows of Glitch › Upscale: where
/// pages are upscaled (Off, this device or the Glitch Assistant) and with
/// which model. With it this is one series' model: Follow default, Off, or a
/// model the chosen processor can run; the processor is the global one.
class MangaUpscaleTileGlitch extends ConsumerWidget {
  const MangaUpscaleTileGlitch({super.key, this.mangaId});
  final int? mangaId;
  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      mangaId == null ? _global(context, ref) : _series(context, ref, mangaId!);

  Widget _global(BuildContext context, WidgetRef ref) {
    final ko = context.koGlitch;
    final setting = ref.watch(mangaUpscaleProviderGlitch);
    final remote = ref.watch(remoteUpscaleConfigProviderGlitch).value;
    final available = ref.watch(availableMangaUpscaleModesProviderGlitch);
    final choices = ref.watch(upscaleModelChoicesProviderGlitch);
    final global = setting.value ?? MangaUpscaleModeGlitch.off;
    final processor = upscaleProcessorGlitch(global, remote);
    final model = globalUpscaleModelGlitch(global, remote);
    final processorTitle = ko ? '처리 장치' : 'Run on';
    final modelTitle = ko ? '모델' : 'Model';
    Future<void> save(MangaUpscaleModeGlitch mode, {bool? assistant}) async {
      try {
        await ref.read(mangaUpscaleProviderGlitch.notifier).set(mode);
        final config = ref.read(remoteUpscaleConfigProviderGlitch).value;
        if (assistant != null &&
            config != null &&
            config.enabled != assistant) {
          await ref
              .read(remoteUpscaleConfigProviderGlitch.notifier)
              .set(config.copyWith(enabled: assistant));
        }
      } catch (_) {
        if (context.mounted) toastSaveFailedGlitch(context);
      }
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ShioriSettingRow(
          title: processorTitle,
          trailing: Text(upscaleProcessorLabelGlitch(processor, ko)),
          onTap: !setting.hasValue
              ? null
              : () async {
                  final picked = await showShioriChoice<UpscaleProcessorGlitch>(
                    context,
                    title: processorTitle,
                    selected: processor,
                    options: [
                      for (final option in UpscaleProcessorGlitch.values)
                        ShioriChoice(
                          option,
                          upscaleProcessorLabelGlitch(option, ko),
                        ),
                    ],
                  );
                  if (picked == null || picked == processor) return;
                  if (!context.mounted) return;
                  switch (picked) {
                    case UpscaleProcessorGlitch.off:
                      await save(MangaUpscaleModeGlitch.off);
                    case UpscaleProcessorGlitch.device:
                      final local = [
                        for (final mode in available)
                          if (mode != MangaUpscaleModeGlitch.off) mode,
                      ];
                      await save(
                        local.contains(model)
                            ? model
                            : local.firstOrNull ??
                                  MangaUpscaleModeGlitch.anime4k,
                        assistant: false,
                      );
                    case UpscaleProcessorGlitch.assistant:
                      await save(
                        MangaUpscaleModeGlitch.onAssistant.contains(model)
                            ? model
                            : MangaUpscaleModeGlitch.mangajanai,
                        assistant: true,
                      );
                  }
                },
        ),
        if (processor != UpscaleProcessorGlitch.off)
          ShioriSettingRow(
            title: modelTitle,
            subtitle:
                (processor == UpscaleProcessorGlitch.device ||
                        model.localOnly) &&
                    !available.contains(model)
                ? _downloadHint(ko)
                : null,
            trailing: Text(model.label(ko)),
            onTap: !setting.hasValue
                ? null
                : () async {
                    final picked =
                        await showShioriChoice<MangaUpscaleModeGlitch>(
                          context,
                          title: modelTitle,
                          selected: model,
                          options: [
                            for (final mode in choices)
                              ShioriChoice(
                                mode,
                                mode.label(ko),
                                subtitle: mangaUpscaleModelSubtitleGlitch(
                                  mode,
                                  ko,
                                ),
                              ),
                          ],
                        );
                    if (picked == null || !context.mounted) return;
                    await save(
                      picked,
                      assistant: processor == UpscaleProcessorGlitch.assistant,
                    );
                  },
          ),
      ],
    );
  }

  Widget _series(BuildContext context, WidgetRef ref, int mangaId) {
    final ko = context.koGlitch;
    final title = ko ? '이 작품의 모델' : 'Model for this series';
    final setting = ref.watch(requestedMangaUpscaleProviderGlitch(mangaId));
    final override = ref.watch(mangaUpscaleOverrideProviderGlitch(mangaId));
    final remote = ref.watch(remoteUpscaleConfigProviderGlitch).value;
    final global =
        ref.watch(mangaUpscaleProviderGlitch).value ??
        MangaUpscaleModeGlitch.off;
    final available = ref.watch(availableMangaUpscaleModesProviderGlitch);
    final choices = ref.watch(upscaleModelChoicesProviderGlitch);
    final requested = setting.value;
    final mode = requested == null
        ? null
        : globalUpscaleModelGlitch(requested, remote);
    final own = override.value;
    final label = (mode ?? MangaUpscaleModeGlitch.off).label(ko);
    return ShioriSettingRow(
      title: title,
      subtitle:
          mode != null &&
              !mode.remoteOnly &&
              !available.contains(mode) &&
              (mode.localOnly || !upscaleOnAssistantGlitch(global, remote))
          ? _downloadHint(ko)
          : null,
      trailing: Text(
        own == null ? '${ko ? '기본값' : 'Default'} · $label' : label,
      ),
      onTap: !setting.hasValue
          ? null
          : () async {
              final selection = await showShioriChoice<String>(
                context,
                title: title,
                selected: own?.name ?? 'default',
                options: [
                  ShioriChoice('default', ko ? '기본값 따르기' : 'Follow default'),
                  for (final mode in [MangaUpscaleModeGlitch.off, ...choices])
                    ShioriChoice(
                      mode.name,
                      mode.label(ko),
                      subtitle: mangaUpscaleModelSubtitleGlitch(mode, ko),
                    ),
                ],
              );
              if (selection == null || !context.mounted) return;
              try {
                await ref
                    .read(mangaUpscaleOverrideProviderGlitch(mangaId).notifier)
                    .set(
                      selection == 'default'
                          ? null
                          : MangaUpscaleModeGlitch.parse(selection),
                    );
              } catch (_) {
                if (context.mounted) toastSaveFailedGlitch(context);
              }
            },
    );
  }
}

UChapDataPreload upscaledPageGlitch(
  UChapDataPreload data,
  String path, {
  Rect? cropRect,
}) {
  final rect = data.srcRect ?? cropRect;
  return UChapDataPreload(
    data.chapter,
    null,
    data.pageUrl,
    true,
    null,
    data.index,
    data.chapterUrlModel,
    data.pageIndex,
    mangaName: data.mangaName,
    isLastChapter: data.isLastChapter,
    srcRect: rect == null
        ? null
        : Rect.fromLTRB(
            rect.left * 2,
            rect.top * 2,
            rect.right * 2,
            rect.bottom * 2,
          ),
    localImagePath: path,
  )..resolvedFilePath = path;
}

typedef UpscaleBuilderGlitch = Widget Function(
  UChapDataPreload data,
  int scale,
  VoidCallback ready,
);

class MangaUpscaleGlitch extends ConsumerStatefulWidget {
  const MangaUpscaleGlitch({
    super.key,
    required this.data,
    required this.image,
    required this.builder,
    this.visible = true,
    this.cropBorders = false,
    this.controller,
  });
  final UChapDataPreload data;
  final ImageProvider image;
  final UpscaleBuilderGlitch builder;
  final bool visible;
  final bool cropBorders;
  final SubsamplingScaleImageViewController? controller;
  @override
  ConsumerState<MangaUpscaleGlitch> createState() => _MangaUpscaleGlitchState();
}

class _MangaUpscaleGlitchState extends ConsumerState<MangaUpscaleGlitch>
    with WidgetsBindingObserver {
  Timer? _idle;
  ScrollPosition? _scroll;
  UpscaleJobGlitch? _job;
  UpscaleStageGlitch? _stage;
  bool _shown = false;
  UChapDataPreload? _enhanced;
  MangaUpscaleModeGlitch _mode = MangaUpscaleModeGlitch.off;
  String? _failure;
  bool _background = false;
  bool _downloaded = false;
  bool _cacheChecked = false, _checkingCache = false;
  bool _settleJob = false;
  int _cacheEpoch = 0;
  ({double scale, Offset center})? _restore;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scroll = Scrollable.maybeOf(context)?.position;
    if (scroll != _scroll) {
      _scroll?.isScrollingNotifier.removeListener(_onScroll);
      _scroll = scroll;
      scroll?.isScrollingNotifier.addListener(_onScroll);
    }
  }

  @override
  void didUpdateWidget(covariant MangaUpscaleGlitch old) {
    super.didUpdateWidget(old);
    if (widget.data != old.data || widget.cropBorders != old.cropBorders) {
      if (widget.data == old.data && _enhanced != null) _captureView(0.5);
      _cancel();
      releaseDecodedPageGlitch(_enhanced);
      _enhanced = null;
      _downloaded = false;
      _failure = null;
      if (widget.data != old.data) _restore = null;
      _cacheChecked = false;
      _checkingCache = false;
      _cacheEpoch++;
    } else if (!widget.visible && _enhanced == null) {
      _cancel();
    } else if (widget.visible && !old.visible && _enhanced == null) {
      _cacheChecked = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) return;
    _background = state != AppLifecycleState.resumed;
    if (_background) {
      _cancel();
    } else {
      _schedule();
    }
  }

  void _cancel() {
    _idle?.cancel();
    _idle = null;
    _settleJob = false;
    final job = _job;
    if (job != null) UpscaleEngineGlitch.instance.cancel(job);
    _job = null;
    _stage = null;
  }

  UpscaleJobGlitch _newJob() => UpscaleJobGlitch(
    onStage: (stage) {
      if (mounted && _stage != stage) setState(() => _stage = stage);
    },
  );

  void _onScroll() {
    if (_scroll?.isScrollingNotifier.value == true && _enhanced == null) {
      _idle?.cancel();
      _idle = null;
      _settleJob = _job != null;
      if (_job == null) _cacheChecked = false;
    }
    _schedule();
  }

  bool _onScreen() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return false;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    return rect.overlaps(Offset.zero & MediaQuery.sizeOf(context));
  }

  void _schedule() {
    if (_downloaded ||
        _mode == MangaUpscaleModeGlitch.off ||
        _background ||
        _enhanced != null ||
        _failure != null) {
      return;
    }
    if (!_cacheChecked) {
      if (!_checkingCache) unawaited(_checkCache());
      return;
    }
    if (!widget.visible || _idle != null) return;
    if (_job != null && !_settleJob) return;
    _idle = Timer(const Duration(milliseconds: 350), () {
      _idle = null;
      if (!mounted || _scroll?.isScrollingNotifier.value == true) return;
      final settle = _settleJob;
      _settleJob = false;
      if (widget.controller == null && !_onScreen()) {
        if (settle) _cancel();
        return;
      }
      if (_job == null) unawaited(_start());
    });
  }

  Future<void> _checkCache() async {
    _checkingCache = true;
    final epoch = _cacheEpoch;
    final path =
        widget.data.resolvedFilePath ??
        widget.data.localImagePath ??
        (widget.data.isLocale == true
            ? await widget.data.getLocalFilePath
            : null);
    final alreadyUpscaled = path != null && await isUpscaledImageGlitch(path);
    if (!mounted || epoch != _cacheEpoch) return;
    if (alreadyUpscaled) {
      setState(() {
        _downloaded = true;
        _checkingCache = false;
        _cacheChecked = true;
      });
      return;
    }
    UpscaleCacheEntryGlitch? cached;
    UChapDataPreload? enhanced;
    try {
      cached = path == null
          ? null
          : await UpscaleEngineGlitch.instance.cachedResult(
              path,
              _mode.nativeMode,
            );
      if (cached?.path != null) {
        enhanced = await _preparePage(cached!.path!, path!);
      }
    } catch (_) {
      cached = null;
    }
    if (!mounted || epoch != _cacheEpoch) return;
    _checkingCache = false;
    _cacheChecked = true;
    final result = cached;
    if (result != null) {
      setState(() {
        _failure = result.failure;
        if (result.path != null) {
          _job ??= _newJob();
          unawaited(
            UpscaleEngineGlitch.instance.run(_job!, path!, _mode.nativeMode),
          );
          _captureView(2);
          _enhanced = enhanced;
          _shown = false;
        }
      });
    }
    _schedule();
  }

  Future<void> _start() async {
    final data = widget.data;
    final run = ref.read(upscaleRunnerProviderGlitch);
    final mode = _mode;
    final job = _newJob();
    _job = job;
    setState(() {});
    String? result;
    UChapDataPreload? enhanced;
    try {
      final path =
          await data.getLocalFilePath ??
          (await loadImageFileGlitch(widget.image))?.path;
      if (!job.cancelled && path != null) {
        result = await run(job, path, mode.nativeMode);
        if (result != null && !job.cancelled) {
          enhanced = await _preparePage(result, path);
        }
      }
    } catch (error) {
      result = null;
      job.failure = 'source';
      debugPrint('[GlitchUpscale] source ${error.runtimeType}');
    }
    await UpscaleEngineGlitch.instance.waitUntilIdle(job);
    if (!mounted || job.cancelled || widget.data != data) return;
    if (result != null) _captureView(2);
    setState(() {
      _downloaded = job.failure == 'already_upscaled';
      _failure = result == null && !_downloaded
          ? (job.failure ?? 'source')
          : null;
      if (result != null) {
        _enhanced = enhanced;
        _shown = false;
      }
    });
  }

  Future<UChapDataPreload> _preparePage(String result, String original) async {
    final data = widget.data;
    final crop = widget.cropBorders && data.srcRect == null
        ? await cropRectGlitch(original, normalized: false)
        : null;
    if (widget.cropBorders && data.srcRect == null && crop == null) {
      throw StateError('Original crop unavailable');
    }
    return upscaledPageGlitch(data, result, cropRect: crop);
  }

  bool _readySync() {
    final path = widget.data.resolvedFilePath ?? widget.data.localImagePath;
    return path != null &&
        UpscaleEngineGlitch.instance.isReadySync(path, _mode.nativeMode);
  }

  void _captureView(double ratio) {
    final controller = widget.controller;
    final center = controller?.center;
    if (controller != null && controller.isReady && center != null) {
      _restore = (scale: controller.scale / ratio, center: center * ratio);
    }
  }

  void _ready() {
    if (_enhanced != null && !_shown) {
      _shown = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
    final restore = _restore;
    _restore = null;
    if (restore != null) {
      widget.controller?.setScaleAndCenter(restore.scale, restore.center);
    }
  }

  @override
  Widget build(BuildContext context) {
    final showDownloadLabel =
        ref
            .watch(
              upscaleOptionProviderGlitch(UpscaleOptionGlitch.downloadLabel),
            )
            .asData
            ?.value ??
        UpscaleOptionGlitch.downloadLabel.defaultValue;
    final mode =
        ref
            .watch(
              effectiveMangaUpscaleProviderGlitch(widget.data.chapter?.mangaId),
            )
            .asData
            ?.value ??
        MangaUpscaleModeGlitch.off;
    if (_mode != mode) {
      if (_enhanced != null) _captureView(0.5);
      _cancel();
      releaseDecodedPageGlitch(_enhanced);
      _enhanced = null;
      _shown = false;
      _failure = null;
      _mode = mode;
      _cacheChecked = false;
      _checkingCache = false;
      _cacheEpoch++;
    }
    if (showDownloadLabel &&
        mode == MangaUpscaleModeGlitch.off &&
        !_downloaded &&
        !_cacheChecked &&
        !_checkingCache) {
      unawaited(_checkCache());
    }
    _schedule();
    final child = widget.builder(
      _enhanced ?? widget.data,
      _enhanced == null ? 1 : 2,
      _ready,
    );
    final ko = context.koGlitch;
    final label = _failure != null
        ? switch (_failure) {
            'size_limit' => ko ? '원본 · 보정 크기 제한' : 'Original · Size limit',
            'unsupported' =>
              ko
                  ? '원본 · 지원하지 않는 형식 또는 기기'
                  : 'Original · Unsupported image or device',
            'remote' => ko ? '원본 · 원격 서버 오류' : 'Original · Remote server error',
            'remote_only' =>
              ko ? '원본 · 원격 업스케일 필요' : 'Original · Remote upscale required',
            _ => ko ? '원본 · 보정 실패' : 'Original · Enhancement failed',
          }
        : RemoteUpscaleConfigStoreGlitch.current.modelOr(mode).label(ko);
    final stage = _downloaded || (_enhanced != null ? _shown : _readySync())
        ? UpscaleStageGlitch.ready
        : _failure != null
        ? null
        : _stage ??
              (_job == null
                  ? UpscaleStageGlitch.waiting
                  : UpscaleStageGlitch.processing);
    return Stack(
      fit: StackFit.passthrough,
      children: [
        child,
        Positioned.fill(
          child: PageTranslateOverlayGlitch(
            data: widget.data,
            image: widget.image,
            controller: widget.controller,
            visible: widget.visible,
          ),
        ),
        if (_downloaded || mode != MangaUpscaleModeGlitch.off)
          Positioned(
            right: ShioriSpace.s12,
            bottom: ShioriSpace.s8,
            child: PageCurlOverlayGlitch(
              child: UpscaleStatusGlitch(
                label: _downloaded
                    ? (ko ? '다운로드 업스케일' : 'Download upscaled')
                    : label,
                downloaded: _downloaded,
                stage: stage,
              ),
            ),
          ),
      ],
    );
  }

  @override
  void dispose() {
    _cancel();
    _scroll?.isScrollingNotifier.removeListener(_onScroll);
    WidgetsBinding.instance.removeObserver(this);
    releaseDecodedPageGlitch(_enhanced);
    super.dispose();
  }
}
