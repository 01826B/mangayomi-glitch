import 'model_store_glitch.dart';

import 'package:mangayomi/glitch/providers/neural_engine_glitch.dart';

import 'package:mangayomi/glitch/services/file_setting_glitch.dart';
import 'package:mangayomi/glitch/services/atomic_json_glitch.dart';
import 'package:mangayomi/glitch/repositories/title_settings_files_glitch.dart';
import 'package:mangayomi/glitch/services/upscale/upscale_metalfx_glitch.dart';
import 'package:mangayomi/glitch/services/extension_upscale_glitch.dart';
import 'package:mangayomi/repositories/manga_repository.dart';

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/glitch/services/upscale/remote_upscale_glitch.dart';
import 'package:mangayomi/glitch/services/upscale/upscale_engine_glitch.dart';
import 'package:path_provider/path_provider.dart';

final upscaleRunnerProviderGlitch =
    Provider<Future<String?> Function(UpscaleJobGlitch, String, int)>(
      (ref) => UpscaleEngineGlitch.instance.run,
    );

enum MangaUpscaleModeGlitch {
  off,
  anime4k,
  waifu2x,
  realcugan,
  realesrgan,
  mangajanai,
  metalfx,

  remote,
  janaiSpan,

  /// On-device models shipped with the app as a bundled ZIP. They are local
  /// only: the Glitch Assistant never runs them and they are never offered
  /// where the Assistant's server model is chosen.
  openComicFast,
  artCnn,
  fallinSoft;

  int get nativeMode => switch (this) {
    off => 0,
    remote => -1,
    waifu2x => 1,
    anime4k => 2,
    realcugan => 3,
    realesrgan => 4,
    mangajanai => 5,
    metalfx => 7,
    janaiSpan => 8,
    openComicFast => 9,
    artCnn => 10,
    fallinSoft => 11,
  };

  String label(bool ko) => switch (this) {
    off => ko ? '끄기' : 'Off',
    anime4k => 'Anime4K',
    waifu2x => 'waifu2x',
    realcugan => 'Real-CUGAN',
    realesrgan => 'Real-ESRGAN',
    mangajanai => 'JaNai',
    metalfx => 'MetalFX',
    janaiSpan => 'JaNai (SPAN)',
    openComicFast => 'OpenComic Fast v3',
    artCnn => 'ArtCNN C4F32',
    fallinSoft => 'Fallin Soft',
    remote => ko ? '글리치 어시스턴트' : 'Glitch Assistant',
  };
  static MangaUpscaleModeGlitch parse(String value) => switch (value) {
    'anime4k' => anime4k,
    'waifu2x' => waifu2x,
    'realcugan' => realcugan,
    'realesrgan' => realesrgan,
    'janai' || 'mangajanai' || 'illustrationjanai' => mangajanai,
    'remote' => remote,
    'metalfx' => metalfx,
    'janaiSpan' => janaiSpan,
    'openComicFast' || 'opencomicfast' || 'opencomic_fast' => openComicFast,
    'artCnn' || 'artcnn' || 'art_cnn' => artCnn,
    'fallinSoft' || 'fallinsoft' || 'fallin_soft' => fallinSoft,
    _ => off,
  };

  bool get remoteOnly => this == remote || this == mangajanai;

  /// The bundled 2x models that run through the native ncnn runtime.
  bool get ncnnOnly =>
      this == openComicFast || this == artCnn || this == fallinSoft;

  /// Models that run only on this device. The legacy [metalfx] and
  /// [janaiSpan] entries predate the bundled ones; [openComicFast],
  /// [artCnn] and [fallinSoft] are bundled on-device 2x models.
  bool get localOnly =>
      this == metalfx ||
      this == janaiSpan ||
      this == openComicFast ||
      this == artCnn ||
      this == fallinSoft;
  static List<MangaUpscaleModeGlitch> get local => values
      .where(
        (mode) =>
            !mode.remoteOnly &&
            (mode != metalfx || metalFXPlatformGlitch) &&
            (!mode.ncnnOnly || ncnnPlatformGlitch),
      )
      .toList();

  /// The models the Glitch Assistant can run.
  static List<MangaUpscaleModeGlitch> get onAssistant =>
      values.where((mode) => mode.nativeMode > 0 && !mode.localOnly).toList();
  static MangaUpscaleModeGlitch fromNative(int mode) => values.firstWhere(
    (m) => m.nativeMode == (mode == 6 ? 5 : mode),
    orElse: () => off,
  );
}

/// Platforms whose build ships the native ncnn runtime for the bundled
/// on-device 2x models. Linux is not wired yet.
bool get ncnnPlatformGlitch =>
    Platform.isAndroid ||
    Platform.isIOS ||
    Platform.isMacOS ||
    Platform.isWindows;

MangaUpscaleModeGlitch resolveRemoteDownloadModeGlitch(
  RemoteUpscaleConfigGlitch remote,
  MangaUpscaleModeGlitch reader,
) =>
    !remote.activeFor(reader.localOnly ? 0 : reader.nativeMode) ||
        (remote.mode == 0 && reader.localOnly)
    ? MangaUpscaleModeGlitch.off
    : MangaUpscaleModeGlitch.fromNative(remote.modelFor(reader.nativeMode));

/// Where pages are upscaled, the global choice on Glitch › Upscale. The
/// processor is remembered while upscaling is off, so a series that turns
/// upscaling on still uses it.
enum UpscaleProcessorGlitch { off, device, assistant }

/// Whether [global] and [remote] put upscaling on the Glitch Assistant
/// rather than this device, whether or not upscaling is on.
bool upscaleOnAssistantGlitch(
  MangaUpscaleModeGlitch global,
  RemoteUpscaleConfigGlitch? remote,
) => global.remoteOnly || (remote?.enabled ?? false);

UpscaleProcessorGlitch upscaleProcessorGlitch(
  MangaUpscaleModeGlitch global,
  RemoteUpscaleConfigGlitch? remote,
) => global == MangaUpscaleModeGlitch.off
    ? UpscaleProcessorGlitch.off
    : upscaleOnAssistantGlitch(global, remote)
    ? UpscaleProcessorGlitch.assistant
    : UpscaleProcessorGlitch.device;

/// The model the global setting upscales with. The legacy "Glitch
/// Assistant" choice stands for the Assistant's own server model.
MangaUpscaleModeGlitch globalUpscaleModelGlitch(
  MangaUpscaleModeGlitch global,
  RemoteUpscaleConfigGlitch? remote,
) => global == MangaUpscaleModeGlitch.remote
    ? MangaUpscaleModeGlitch.fromNative(
        (remote ?? const RemoteUpscaleConfigGlitch()).modelFor(-1),
      )
    : global;

bool _licenseRegistered = false;
final mangaUpscaleProviderGlitch =
    AsyncNotifierProvider<MangaUpscaleSettingGlitch, MangaUpscaleModeGlitch>(
      MangaUpscaleSettingGlitch.new,
    );

class MangaUpscaleSettingGlitch extends AsyncNotifier<MangaUpscaleModeGlitch>
    with SerialWritesGlitch<MangaUpscaleModeGlitch> {
  MangaUpscaleSettingGlitch({this.fileName = 'glitch_manga_upscale'});
  final String fileName;
  Future<File> _file() async =>
      File('${(await getApplicationSupportDirectory()).path}/$fileName');
  @override
  Future<MangaUpscaleModeGlitch> build() async {
    if (!_licenseRegistered) {
      _licenseRegistered = true;
      LicenseRegistry.addLicense(() async* {
        for (final name in [
          'anime4k',
          'waifu2x',
          'realcugan',
          'realesrgan',
          'mangajanai',
          'upscale_gpu',
        ]) {
          yield LicenseEntryWithLineBreaks([
            name,
          ], await rootBundle.loadString('assets/${name}_license_glitch.txt'));
        }
      });
    }
    try {
      return MangaUpscaleModeGlitch.parse(await (await _file()).readAsString());
    } catch (_) {
      return MangaUpscaleModeGlitch.off;
    }
  }

  Future<void> set(MangaUpscaleModeGlitch value) => writeGlitch(() async {
    await writeTextFileGlitch(await _file(), value.name);
    return value;
  });
}

final titleReaderSettingsChangedGlitch = ValueNotifier(0);

final mangaUpscaleOverrideProviderGlitch =
    AsyncNotifierProvider.family<
      MangaUpscaleOverrideGlitch,
      MangaUpscaleModeGlitch?,
      int
    >(MangaUpscaleOverrideGlitch.new);

class MangaUpscaleOverrideGlitch
    extends AsyncNotifier<MangaUpscaleModeGlitch?> {
  MangaUpscaleOverrideGlitch(this.mangaId);
  final int mangaId;

  static Future<void> resetAll() {
    return mangaUpscaleWritesGlitch.run(() async {
      final directory = Directory(
        '${(await getApplicationSupportDirectory()).path}/glitch_manga_upscale_overrides',
      );
      if (await directory.exists()) {
        await for (final file in directory.list()) {
          if (file is File &&
              RegExp(r'^\d+$').hasMatch(file.uri.pathSegments.last)) {
            await file.writeAsString('default', flush: true);
          }
        }
      }
      titleReaderSettingsChangedGlitch.value++;
    });
  }

  static Future<void> delete(int mangaId) =>
      deleteTitleSettingFileGlitch(mangaUpscaleOverridesDirGlitch, mangaId);

  Future<File> _file() async => File(
    '${(await getApplicationSupportDirectory()).path}/glitch_manga_upscale_overrides/$mangaId',
  );
  @override
  Future<MangaUpscaleModeGlitch?> build() async {
    try {
      final file = await _file();
      if (!await file.exists()) return null;
      final value = await file.readAsString();
      return MangaUpscaleModeGlitch.values
          .where((mode) => mode.name == value)
          .firstOrNull;
    } on FileSystemException catch (error) {
      if (error.osError?.errorCode == 2) return null;
      rethrow;
    }
  }

  Future<void> set(MangaUpscaleModeGlitch? value) async {
    await mangaUpscaleWritesGlitch.run(() async {
      await future;
      await writeTextFileGlitch(await _file(), value?.name ?? 'default');
      if (ref.mounted) state = AsyncData(value);
      titleReaderSettingsChangedGlitch.value++;
    });
  }
}

final requestedMangaUpscaleProviderGlitch =
    Provider.family<AsyncValue<MangaUpscaleModeGlitch>, int?>((ref, mangaId) {
      var fallback = ref.watch(mangaUpscaleProviderGlitch);
      if (mangaId == null) return fallback;
      final global = fallback;
      fallback = ref
          .watch(extensionMangaUpscaleProviderGlitch)
          .when(
            data: (modes) {
              if (modes.isEmpty) return global;
              final sourceId = ref.watch(
                mangaUpscaleSourceProviderGlitch(mangaId),
              );
              final mode = modes[sourceId];
              return mode == null ||
                      (mode == MangaUpscaleModeGlitch.metalfx &&
                          !metalFXPlatformGlitch)
                  ? global
                  : AsyncData(mode);
            },
            loading: () => const AsyncLoading(),
            error: (error, stack) => AsyncError(error, stack),
          );
      return ref
          .watch(mangaUpscaleOverrideProviderGlitch(mangaId))
          .when(
            data: (mode) =>
                mode == null ||
                    (mode == MangaUpscaleModeGlitch.metalfx &&
                        !metalFXPlatformGlitch)
                ? fallback
                : AsyncData(mode),
            loading: () => const AsyncLoading(),
            error: (error, stack) => AsyncError(error, stack),
          );
    });

final mangaUpscaleSourceProviderGlitch = Provider.family<int?, int>(
  (ref, id) => mangaRepository.findById(id)?.sourceId,
);

final extensionMangaUpscaleProviderGlitch =
    AsyncNotifierProvider<
      ExtensionUpscaleSettingGlitch<MangaUpscaleModeGlitch>,
      Map<int, MangaUpscaleModeGlitch>
    >(
      () => ExtensionUpscaleSettingGlitch(
        'glitch_extension_manga_upscale.json',
        MangaUpscaleModeGlitch.values,
      ),
    );

final availableMangaUpscaleModesProviderGlitch =
    Provider<List<MangaUpscaleModeGlitch>>((ref) {
      if (NeuralEngineGlitch.android) {
        ref.watch(neuralEngineProviderGlitch);
        ref.watch(npuPrepareProviderGlitch);
      }
      final installed =
          ref.watch(installedUpscaleModelsProviderGlitch).value ?? <int>{};
      return MangaUpscaleModeGlitch.local
          .where(
            (mode) =>
                mode == MangaUpscaleModeGlitch.off ||
                mode == MangaUpscaleModeGlitch.metalfx ||
                (NeuralEngineGlitch.android &&
                    neuralEngineAppliesGlitch(mode.nativeMode)) ||
                installed.contains(mode.nativeMode),
          )
          .toList();
    });

/// The models to offer wherever a manga upscale model is picked: those the
/// chosen processor can run. Off is not included.
final upscaleModelChoicesProviderGlitch =
    Provider<List<MangaUpscaleModeGlitch>>((ref) {
      final global =
          ref.watch(mangaUpscaleProviderGlitch).value ??
          MangaUpscaleModeGlitch.off;
      final remote = ref.watch(remoteUpscaleConfigProviderGlitch).value;
      if (upscaleOnAssistantGlitch(global, remote)) {
        return MangaUpscaleModeGlitch.onAssistant;
      }
      return [
        for (final mode in ref.watch(availableMangaUpscaleModesProviderGlitch))
          if (mode != MangaUpscaleModeGlitch.off) mode,
      ];
    });

final effectiveMangaUpscaleProviderGlitch =
    Provider.family<AsyncValue<MangaUpscaleModeGlitch>, int?>((ref, id) {
      final requested = ref.watch(requestedMangaUpscaleProviderGlitch(id));
      final available = ref.watch(availableMangaUpscaleModesProviderGlitch);
      final mode = requested.value;
      if (mode == null || mode.remoteOnly || available.contains(mode)) {
        return requested;
      }
      final remote = ref.watch(remoteUpscaleConfigProviderGlitch).value;
      return requested.whenData(
        (mode) => !mode.localOnly && remote?.activeFor(mode.nativeMode) == true
            ? mode
            : MangaUpscaleModeGlitch.off,
      );
    });
