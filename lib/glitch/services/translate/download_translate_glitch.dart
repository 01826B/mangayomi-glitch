import 'package:mangayomi/glitch/repositories/page_translation_cache_glitch.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:mangayomi/glitch/services/atomic_json_glitch.dart';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/widgets.dart';
import 'package:mangayomi/glitch/services/translate/novel_translation_runtime_glitch.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/glitch/providers/download_translate_setting_glitch.dart';
import 'package:mangayomi/glitch/services/isolate_service_glitch.dart';
import 'package:mangayomi/glitch/services/reader/reading_session_glitch.dart';
import 'package:mangayomi/glitch/services/translate/ai_api_glitch.dart';
import 'package:mangayomi/glitch/services/translate/page_translate_glitch.dart';
import 'package:mangayomi/glitch/services/upscale/remote_upscale_glitch.dart';
import 'package:mangayomi/glitch/services/upscale/upscale_glitch.dart'
    show titleReaderSettingsChangedGlitch;
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/repositories/download_repository.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/services/archive_reader/providers/archive_reader_providers.dart';
import 'package:mangayomi/services/downloaded_chapter.dart';
import 'package:mangayomi/utils/downloaded_page_file.dart';
import 'package:mangayomi/utils/log/logger.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

typedef DownloadTranslatePageGlitch = Future<Object?> Function(
  String path, {
  required String source,
  required String target,
  String ocr,
  String translator,
  bool compatible,
  bool consistencySummary,
  Chapter? contextChapter,
  int? pageCount,
  String? series,
  String? chapter,
  String? cacheOwner,
  int? page,
  GlitchRequestCancellation? cancellation,
});

typedef ArchivePagesGlitch = ({
  List<Uint8List? Function()> pages,
  Future<void> Function() close,
});

Future<void> translateDownloadedChapterGlitch({
  required Chapter chapter,
  required DownloadedChapter downloaded,
  required PageTranslateSettingGlitch setting,
  required Locale locale,
  required Future<ArchivePagesGlitch> Function(String path) archivePages,
  required DownloadTranslatePageGlitch translate,
  GlitchRequestCancellation? cancellation,
  Future<bool> Function()? allowed,
}) async {
  final manga = chapter.manga.value;
  final source = setting.resolvedSource(manga?.lang);
  final target = setting.resolvedTarget(locale);
  if (source == target) return;
  final archive = downloaded.archive;
  final opened = archive == null ? null : await archivePages(archive.path);
  Directory? temporary;
  try {
    if (archive != null) {
      temporary = await Directory.systemTemp.createTemp(
        'glitch_download_translate_',
      );
    }
    final pages = opened?.pages ?? const <Uint8List? Function()>[];
    final count = archive == null ? downloaded.pageCount : pages.length;
    final id = chapter.id;
    void progress(int done) {
      if (id != null) {
        downloadTranslateStateGlitch(
          id,
          DownloadTranslateStateGlitch.running,
          done: done,
          total: count,
        );
      }
    }

    for (var i = 0; i < count; i++) {
      progress(i);
      cancellation?.throwIfCancelled();
      if (allowed != null && !await allowed()) {
        throw const GlitchRequestCancelled();
      }
      cancellation?.throwIfCancelled();
      final bytes = archive == null ? null : pages[i]();
      final file = archive == null
          ? await findDownloadedPageFileAsync(downloaded.pagesDirectory!, i)
          : bytes == null
          ? null
          : await File('${temporary!.path}/$i${detectImageExtension(bytes)}')
                .writeAsBytes(bytes);
      if (file == null) {
        throw FileSystemException('Missing downloaded page $i', archive?.path);
      }
      final path = file.path;
      try {
        await translate(
          path,
          source: source,
          target: target,
          ocr: setting.ocr,
          translator: setting.translator,
          compatible: setting.compatible,
          consistencySummary: setting.effectiveConsistencySummary,
          contextChapter: chapter,
          pageCount: count,
          series: manga == null ? null : '${manga.source}/${manga.name}',
          chapter: assistantChapterGlitch(chapter),
          cacheOwner: pageCacheOwnerGlitch(chapter),
          page: i,
          cancellation: cancellation,
        );
      } on HttpException catch (error) {
        if (error.message != 'no_text_regions') rethrow;
      } finally {
        if (archive != null) {
          await file.delete();
        }
      }
    }
    progress(count);
  } finally {
    try {
      await opened?.close();
    } finally {
      await temporary?.delete(recursive: true);
    }
  }
}

Future<ArchivePagesGlitch> zipPagesGlitch(String path) async {
  final input = InputFileStream(path);
  try {
    final files =
        ZipDecoder()
            .decodeStream(input)
            .files
            .where(
              (file) =>
                  file.isFile &&
                  !p.basename(file.name).startsWith('.') &&
                  isRecognizedImageFile(file.name),
            )
            .toList()
          // ignore: invalid_use_of_visible_for_testing_member
          ..sort((a, b) => compareArchiveReaderPaths(a.name, b.name));
    return (
      pages: [
        for (final file in files)
          () {
            final bytes = file.readBytes();
            file.clear();
            return bytes;
          },
      ],
      close: input.close,
    );
  } catch (_) {
    await input.close();
    rethrow;
  }
}

String downloadTranslationMarkerNameGlitch(
  int chapterId, {
  required String source,
  required String target,
  required String ocr,
  required String assistant,
  bool compatible = false,
  bool consistencySummary = false,
}) => md5
    .convert(
      utf8.encode(
        '$chapterId|$source|$target|$ocr|$assistant${compatible ? '|plain-v1' : ''}${consistencySummary && !compatible ? '|summary-v2' : ''}',
      ),
    )
    .toString();

Future<File> downloadTranslationMarkerGlitch(
  int chapterId, {
  required String source,
  required String target,
  required String ocr,
  required String assistant,
  bool compatible = false,
  bool consistencySummary = false,
}) async => File(
  '${(await getApplicationSupportDirectory()).path}/glitch_translate/'
  'chapters-v2/${downloadTranslationMarkerNameGlitch(chapterId, source: source, target: target, ocr: ocr, assistant: assistant, compatible: compatible, consistencySummary: consistencySummary)}',
);

enum DownloadTranslateStateGlitch { queued, running, paused, failed }

typedef DownloadTranslateProgressGlitch = ({
  DownloadTranslateStateGlitch state,
  int done,
  int total,
  String? error,
});

final downloadTranslateStatesGlitch =
    ValueNotifier<Map<int, DownloadTranslateProgressGlitch>>(const {});

final downloadTranslateJobsGlitch =
    <int, ({void Function() cancel, void Function()? retry})>{};

final downloadTranslationMarkedGlitch = ValueNotifier<int>(0);

void downloadTranslateStateGlitch(
  int chapterId,
  DownloadTranslateStateGlitch? state, {
  int? done,
  int? total,
  Object? error,
}) {
  final states = {...downloadTranslateStatesGlitch.value};
  if (state == null) {
    states.remove(chapterId);
    downloadTranslateJobsGlitch.remove(chapterId);
  } else {
    final previous = states[chapterId];
    states[chapterId] = (
      state: state,
      done: done ?? previous?.done ?? 0,
      total: total ?? previous?.total ?? 0,
      error: error == null ? null : downloadTranslateReasonGlitch(error),
    );
  }
  downloadTranslateStatesGlitch.value = states;
}

String downloadTranslateReasonGlitch(Object error) => switch (error) {
  AiApiRateLimitedGlitch(:final retryAfter) =>
    'rate limited${retryAfter == null ? '' : ' · ${retryAfter.inSeconds}s'}',
  HttpException(:final message) => message,
  _ => '$error'.split(RegExp(r'[(,\n]')).first.trim(),
};

void cancelDownloadTranslateGlitch(int chapterId) {
  downloadTranslateJobsGlitch[chapterId]?.cancel();
  downloadTranslateStateGlitch(chapterId, null);
}

final _baselineWrites = DbWriteQueue();

Future<File> _translateFileGlitch(String name) async => File(
  '${(await getApplicationSupportDirectory()).path}/glitch_translate/$name',
);

Future<void> excludeDownloadTranslationsGlitch(Set<int> chapterIds) async {
  if (chapterIds.isEmpty) return;
  final baseline = await _translateFileGlitch('downloads_baseline.json');
  await _baselineWrites.run(() async {
    if (!await baseline.exists()) return;
    await writeJsonFileGlitch(
      baseline,
      {
        ...(jsonDecode(await baseline.readAsString()) as List).cast<int>(),
        ...chapterIds,
      }.toList(),
    );
  });
}

Future<void> clearDownloadTranslationsGlitch() async {
  final baseline = await _translateFileGlitch('downloads_baseline.json');
  await _baselineWrites.run(() async {
    if (!await baseline.exists()) return;
    final downloaded = await downloadRepository.watchDownloaded().first;
    await writeJsonFileGlitch(
      baseline,
      {
        ...(jsonDecode(await baseline.readAsString()) as List).cast<int>(),
        ...downloaded.map((row) => row.id).whereType<int>(),
      }.toList(),
    );
  });
  await clearPageTranslateCacheGlitch();
  downloadTranslationMarkedGlitch.value++;
}

Future<Set<int>> downloadTranslationBaselineGlitch(
  File file,
  Set<int> completed,
) => _baselineWrites.run(() async {
  if (await file.exists()) {
    return (jsonDecode(await file.readAsString()) as List).cast<int>().toSet();
  }
  await writeJsonFileGlitch(file, completed.toList());
  return completed;
});

bool downloadTranslationForegroundGlitch(
  AppLifecycleState? state, {
  bool? mobile,
}) =>
    !(mobile ?? (Platform.isIOS || Platform.isAndroid)) ||
    state == null ||
    state == AppLifecycleState.resumed;

final downloadTranslateRunnerProviderGlitch =
    Provider<DownloadTranslateGlitch?>((ref) {
      if (ref.watch(downloadTranslateSettingProviderGlitch).asData?.value !=
          true) {
        return null;
      }
      final runner = DownloadTranslateGlitch(ref)..start();
      ref.onDispose(runner.dispose);
      return runner;
    });

typedef _JobGlitch = ({
  int id,
  Chapter chapter,
  PageTranslateSettingGlitch setting,
  File marker,
  DownloadedChapter downloaded,
});

class DownloadTranslateGlitch {
  DownloadTranslateGlitch(
    this.ref, {
    NovelTranslationRuntimeGlitch? runtime,
    this.pauseFloor = const Duration(minutes: 5),
  }) : _runtime = runtime ?? NovelTranslationRuntimeGlitch();

  final Ref ref;
  final Duration pauseFloor;
  DateTime? _pausedUntil;
  final _done = <int>{};
  final _failedUntil = <int, DateTime>{};
  final NovelTranslationRuntimeGlitch _runtime;
  AppLifecycleListener? _lifecycle;
  Timer? _runtimeTimer;
  Future<bool>? _runtimeCheck;
  bool _foreground = true;
  bool _pendingDownloads = false, _handoff = false;
  StreamSubscription<List<Download>>? _pendingWatch;
  List<Download> _downloads = const [];
  bool _running = false, _dirty = false, _disposed = false;
  Set<int>? _initialIds;
  GlitchRequestCancellation? _cancellation;
  StreamSubscription<List<Download>>? _watch;
  Timer? _retry, _debounce;

  void start() {
    _foreground = downloadTranslationForegroundGlitch(
      WidgetsBinding.instance.lifecycleState,
    );
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _foreground = downloadTranslationForegroundGlitch(state);
        if (_foreground) {
          _runtime.resume();
          _wake();
        }
        if (_remaining > 0) unawaited(_checkRuntime());
      },
    );
    _pendingWatch = downloadRepository.watchPendingStarted().listen((rows) {
      final pending = rows.any(
        (row) => row.chapter.value?.manga.value?.itemType == ItemType.manga,
      );
      if (pending == _pendingDownloads) return;
      if (_pendingDownloads && !pending) _handoff = true;
      _pendingDownloads = pending;
      unawaited(_checkRuntime());
      _wake();
    });
    _watch = downloadRepository.watchDownloaded().listen((rows) {
      _initialIds ??= rows.map((row) => row.id).whereType<int>().toSet();
      _downloads = rows;
      _wake();
    });
    ref.listen(pageTranslateProviderGlitch, (_, _) => _reset());
    ref.listen(remoteUpscaleConfigProviderGlitch, (_, _) => _reset());
    ref.listen(l10nLocaleStateProvider, (_, _) => _reset());
    titleReaderSettingsChangedGlitch.addListener(_reset);
    readingSessionGlitch.addListener(_session);
  }

  void dispose() {
    _disposed = true;
    downloadTranslateStatesGlitch.value = const {};
    _cancellation?.cancel();
    _retry?.cancel();
    _debounce?.cancel();
    _runtimeTimer?.cancel();
    _lifecycle?.dispose();
    unawaited(_runtime.close());
    titleReaderSettingsChangedGlitch.removeListener(_reset);
    readingSessionGlitch.removeListener(_session);
    unawaited(_watch?.cancel());
    unawaited(_pendingWatch?.cancel());
  }

  void _session() {
    if (readingSessionActiveGlitch) {
      _cancellation?.cancel();
    } else {
      _wake();
    }
    unawaited(_checkRuntime());
  }

  void _reset() {
    _done.clear();
    _failedUntil.clear();
    _pausedUntil = null;
    downloadTranslateStatesGlitch.value = const {};
    _cancellation?.cancel();
    _wake();
  }

  void _wake() {
    if (_disposed) return;
    _dirty = true;
    _debounce ??= Timer(const Duration(seconds: 3), () {
      _debounce = null;
      if (!_running && !_disposed) unawaited(_drain());
    });
  }

  Future<bool> _checkRuntime() => _runtimeCheck ??= _refreshRuntime()
      .whenComplete(() => _runtimeCheck = null);

  int get _remaining =>
      !readingSessionActiveGlitch &&
          (_cancellation != null || _pendingDownloads || _handoff)
      ? 1
      : 0;

  Future<bool> _refreshRuntime() async {
    if (_disposed) return false;
    final remaining = _remaining;
    final foreground = _foreground;
    final allowed = await _runtime.check(
      remaining: remaining,
      foreground: foreground,
      wifiOnly:
          (Platform.isIOS || Platform.isAndroid) &&
          ((await settingsRepository.currentAsync)?.downloadOnlyOnWifi ??
              false),
    );
    if (_disposed) return false;
    if (remaining != _remaining || foreground != _foreground) {
      return _refreshRuntime();
    }
    if (!allowed) _cancellation?.cancel();
    _runtimeTimer?.cancel();
    if (_remaining > 0) {
      _runtimeTimer = Timer(const Duration(seconds: 1), () {
        unawaited(_checkRuntime());
      });
    }
    return allowed;
  }

  Future<PageTranslateSettingGlitch?> _setting(int? mangaId) async {
    final override = mangaId == null
        ? null
        : await ref.read(pageTranslateOverrideProviderGlitch(mangaId).future);
    return titlePageTranslateGlitch(
      override,
      await ref.read(pageTranslateProviderGlitch.future),
    );
  }

  void _register(int id, [GlitchRequestCancellation? cancellation]) {
    downloadTranslateJobsGlitch[id] = (
      cancel: () {
        _done.add(id);
        cancellation?.cancel();
      },
      retry: () {
        _failedUntil.remove(id);
        _pausedUntil = null;
        _retry?.cancel();
        _wake();
      },
    );
  }

  Future<File> _marker(
    int chapterId,
    PageTranslateSettingGlitch setting,
    String assistant,
    String? lang,
  ) => downloadTranslationMarkerGlitch(
    chapterId,
    source: setting.resolvedSource(lang),
    target: setting.resolvedTarget(ref.read(l10nLocaleStateProvider)),
    ocr: setting.ocr,
    assistant: assistant,
    compatible: setting.compatible,
    consistencySummary: setting.effectiveConsistencySummary,
  );

  Future<void> _drain() async {
    _running = true;
    try {
      while (_dirty && !_disposed) {
        _dirty = false;
        if (_initialIds == null) return;
        if (_pausedUntil?.isAfter(DateTime.now()) ?? false) return;
        final baselineIds = await downloadTranslationBaselineGlitch(
          await _translateFileGlitch('downloads_baseline.json'),
          _initialIds!,
        );
        final queue = <_JobGlitch>[];
        for (final download in List.of(_downloads)) {
          if (_disposed || readingSessionActiveGlitch) return;
          final id = download.id;
          if (id == null || baselineIds.contains(id) || _done.contains(id)) {
            continue;
          }
          if (_failedUntil[id]?.isAfter(DateTime.now()) == true) continue;
          if (downloadTranslateStatesGlitch.value[id]?.state ==
              DownloadTranslateStateGlitch.running) {
            continue;
          }
          final chapter = download.chapter.value;
          final manga = chapter?.manga.value;
          if (chapter == null ||
              manga == null ||
              manga.itemType != ItemType.manga) {
            _done.add(id);
            continue;
          }
          final setting = await _setting(manga.id);
          if (setting == null || !setting.enabled) {
            _done.add(id);
            continue;
          }
          if (setting.translator ==
              PageTranslateSettingGlitch.translatorPlatform) {
            AppLogger.log(
              'Download translate: ${chapter.name}: skipped (translator default)',
            );
            _done.add(id);
            continue;
          }
          final assistant = setting.usesAssistant
              ? (await RemoteUpscaleConfigStoreGlitch.read()).url.trim()
              : setting.translator;
          if (assistant.isEmpty) return;
          final marker = await _marker(id, setting, assistant, manga.lang);
          if (await marker.exists()) {
            _done.add(id);
            continue;
          }
          final downloaded = await findDownloadedChapter(chapter);
          if (downloaded == null) {
            _done.add(id);
            continue;
          }
          queue.add((
            id: id,
            chapter: chapter,
            setting: setting,
            marker: marker,
            downloaded: downloaded,
          ));
          _register(id);
          downloadTranslateStateGlitch(id, DownloadTranslateStateGlitch.queued);
        }
        for (final (:id, :chapter, :setting, :marker, :downloaded) in queue) {
          if (_disposed || readingSessionActiveGlitch) return;
          if (_done.contains(id)) continue;
          final cancellation = _cancellation = GlitchRequestCancellation();
          _register(id, cancellation);
          downloadTranslateStateGlitch(
            id,
            DownloadTranslateStateGlitch.running,
          );
          try {
            final owner = pageCacheOwnerGlitch(chapter);
            final cacheVersion = pageTranslationCacheGlitch.version(owner);
            await translateDownloadedChapterGlitch(
              chapter: chapter,
              downloaded: downloaded,
              setting: setting,
              locale: ref.read(l10nLocaleStateProvider),
              archivePages: zipPagesGlitch,
              translate: translatePageGlitch,
              cancellation: cancellation,
              allowed: _checkRuntime,
            );
            cancellation.throwIfCancelled();
            await markDownloadTranslationGlitch(marker, owner, cacheVersion);
            downloadTranslateStateGlitch(id, null);
            _done.add(id);
            _failedUntil.remove(id);
          } on GlitchRequestCancelled {
            if (_done.contains(id)) continue;
            downloadTranslateStateGlitch(
              id,
              DownloadTranslateStateGlitch.queued,
            );
            if (!_disposed && !readingSessionActiveGlitch) {
              _retry?.cancel();
              _retry = Timer(const Duration(seconds: 10), _wake);
            }
            return;
          } on AiApiRateLimitedGlitch catch (error) {
            downloadTranslateStateGlitch(
              id,
              DownloadTranslateStateGlitch.paused,
              error: error,
            );
            final pause = Duration(
              seconds: (error.retryAfter ?? pauseFloor).inSeconds.clamp(
                pauseFloor.inSeconds,
                1800,
              ),
            );
            _pausedUntil = DateTime.now().add(pause);
            AppLogger.log(
              'Download translate: ${chapter.name}: rate limited, paused ${pause.inSeconds}s',
              logLevel: LogLevel.warning,
            );
            _retry?.cancel();
            _retry = Timer(pause, _wake);
            return;
          } catch (error) {
            downloadTranslateStateGlitch(
              id,
              DownloadTranslateStateGlitch.failed,
              error: error,
            );
            AppLogger.log(
              'Download translate: ${chapter.name}: $error',
              logLevel: LogLevel.warning,
            );
            _failedUntil[id] = DateTime.now().add(const Duration(minutes: 5));
            _retry?.cancel();
            _retry = Timer(const Duration(minutes: 5), _wake);
          }
        }
      }
    } catch (error) {
      AppLogger.log('Download translate: $error', logLevel: LogLevel.warning);
      if (!_disposed) {
        _retry?.cancel();
        _retry = Timer(const Duration(minutes: 5), _wake);
      }
    } finally {
      _cancellation = null;
      _handoff = false;
      _runtimeTimer?.cancel();
      await _runtimeCheck;
      if (!_disposed) await _checkRuntime();
      _running = false;
      if (_dirty && !_disposed) _wake();
    }
  }
}

Future<void> markDownloadTranslationGlitch(
  File marker,
  String? owner,
  int version,
) async {
  await pageTranslationCacheGlitch.write(marker, owner, version, () async {
    await marker.create(recursive: true);
  });
  downloadTranslationMarkedGlitch.value++;
}
