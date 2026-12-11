import 'dart:io';

import 'package:mangayomi/utils/platform_utils.dart';
import 'package:mangayomi/glitch/services/file_setting_glitch.dart';
import 'package:mangayomi/glitch/services/atomic_json_glitch.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:path_provider/path_provider.dart';
import 'package:mangayomi/glitch/services/extension_upscale_glitch.dart';

enum VideoEnhanceGlitch {
  overlay('glitch_video_overlay');

  const VideoEnhanceGlitch(this.file);
  final String file;

  String title(bool ko) => switch (this) {
    overlay => ko ? '오버레이 통계' : 'Overlay stats',
  };
}

enum VideoPlatformGlitch {
  apple,
  windows,
  linux,
  android;

  static VideoPlatformGlitch get current => isApple
      ? apple
      : Platform.isWindows
      ? windows
      : Platform.isAndroid
      ? android
      : linux;
}

enum VideoInterpolationModeGlitch {
  off,
  vtFrameInterpolation,
  framerate;

  static const file = 'glitch_frame_interpolation_mode';

  String title(bool ko) => switch (this) {
    off => ko ? '끄기' : 'Off',
    vtFrameInterpolation => 'VTFrameInterpolation',
    framerate => 'FFmpeg framerate',
  };

  bool get native => this == vtFrameInterpolation;

  static List<VideoInterpolationModeGlitch> choices([
    VideoPlatformGlitch? platform,
  ]) {
    final p = platform ?? VideoPlatformGlitch.current;
    return [
      off,
      if (p == VideoPlatformGlitch.apple) vtFrameInterpolation,
      if (p == VideoPlatformGlitch.windows || p == VideoPlatformGlitch.linux)
        framerate,
    ];
  }
}

enum VideoUpscaleModeGlitch {
  off,
  videoToolbox,
  metalFx,
  anime4k,
  artcnn;

  static const file = 'glitch_video_upscale_mode';

  String title(bool ko) => switch (this) {
    off => ko ? '끄기' : 'Off',
    videoToolbox => 'VTSuperResolution',
    metalFx => 'MTLFXSpatialScaler',
    anime4k => 'Anime4K',
    artcnn => 'ArtCNN',
  };

  String get native => switch (this) {
    videoToolbox => 'vt',
    metalFx => 'metalfx',
    _ => '',
  };

  static List<VideoUpscaleModeGlitch> choices([VideoPlatformGlitch? platform]) {
    final p = platform ?? VideoPlatformGlitch.current;
    return [
      off,
      if (p == VideoPlatformGlitch.apple) ...[videoToolbox, metalFx],
      anime4k,
      if (p == VideoPlatformGlitch.android) artcnn,
    ];
  }

  List<String> shaders({required bool mobile}) => switch (this) {
    anime4k => [
      'Anime4K_Clamp_Highlights.glsl',
      mobile
          ? 'Anime4K_Upscale_CNN_x2_M.glsl'
          : 'Anime4K_Upscale_CNN_x2_VL.glsl',
      'Anime4K_AutoDownscalePre_x2.glsl',
      'Anime4K_AutoDownscalePre_x4.glsl',
      mobile
          ? 'Anime4K_Upscale_CNN_x2_S.glsl'
          : 'Anime4K_Upscale_CNN_x2_M.glsl',
    ],
    artcnn => [
      mobile ? 'ArtCNN_C4F16.glsl' : 'ArtCNN_C4F32.glsl',
      mobile ? 'CfL_Prediction_Lite.glsl' : 'CfL_Prediction.glsl',
    ],
    _ => const [],
  };
}

final videoEnhanceProviderGlitch =
    AsyncNotifierProvider.family<
      VideoEnhanceSettingGlitch,
      bool,
      VideoEnhanceGlitch
    >(VideoEnhanceSettingGlitch.new);

final videoInterpolationModeProviderGlitch =
    AsyncNotifierProvider<
      VideoModeSettingGlitch<VideoInterpolationModeGlitch>,
      VideoInterpolationModeGlitch
    >(
      () => VideoModeSettingGlitch(
        VideoInterpolationModeGlitch.file,
        VideoInterpolationModeGlitch.choices,
      ),
    );

final videoUpscaleModeProviderGlitch =
    AsyncNotifierProvider<
      VideoModeSettingGlitch<VideoUpscaleModeGlitch>,
      VideoUpscaleModeGlitch
    >(
      () => VideoModeSettingGlitch(
        VideoUpscaleModeGlitch.file,
        VideoUpscaleModeGlitch.choices,
      ),
    );

final extensionVideoUpscaleProviderGlitch =
    AsyncNotifierProvider<
      ExtensionUpscaleSettingGlitch<VideoUpscaleModeGlitch>,
      Map<int, VideoUpscaleModeGlitch>
    >(
      () => ExtensionUpscaleSettingGlitch(
        'glitch_extension_video_upscale.json',
        VideoUpscaleModeGlitch.values,
      ),
    );

final effectiveVideoUpscaleProviderGlitch =
    Provider.family<AsyncValue<VideoUpscaleModeGlitch>, int?>((ref, sourceId) {
      final fallback = ref.watch(videoUpscaleModeProviderGlitch);
      if (sourceId == null) return fallback;
      return ref
          .watch(extensionVideoUpscaleProviderGlitch)
          .when(
            data: (modes) {
              final mode = modes[sourceId];
              return mode == null
                  ? fallback
                  : VideoUpscaleModeGlitch.choices().contains(mode)
                  ? AsyncData(mode)
                  : mode == VideoUpscaleModeGlitch.artcnn
                  ? const AsyncData(VideoUpscaleModeGlitch.off)
                  : fallback;
            },
            loading: () => const AsyncLoading(),
            error: (error, stack) => AsyncError(error, stack),
          );
    });

bool shaderUpscaleWantedGlitch(
  T Function<T>(ProviderListenable<T>) read,
  int? sourceId, [
  VideoPlatformGlitch? platform,
]) {
  final mode = read(effectiveVideoUpscaleProviderGlitch(sourceId))
      .asData
      ?.value;
  final p = platform ?? VideoPlatformGlitch.current;
  return (p == VideoPlatformGlitch.apple || p == VideoPlatformGlitch.linux) &&
      mode != null &&
      mode != VideoUpscaleModeGlitch.off &&
      mode.native.isEmpty;
}

Future<File> _settingFileGlitch(String name) async =>
    File('${(await getApplicationSupportDirectory()).path}/$name');

class VideoEnhanceSettingGlitch extends AsyncNotifier<bool>
    with SerialWritesGlitch<bool> {
  VideoEnhanceSettingGlitch(this.option);
  final VideoEnhanceGlitch option;

  @override
  Future<bool> build() async {
    try {
      return await (await _settingFileGlitch(option.file)).readAsString() ==
          'true';
    } on FileSystemException {
      return false;
    }
  }

  Future<void> set(bool value) => writeGlitch(() async {
    await writeTextFileGlitch(await _settingFileGlitch(option.file), '$value');
    return value;
  });
}

class VideoModeSettingGlitch<T extends Enum> extends AsyncNotifier<T>
    with SerialWritesGlitch<T> {
  VideoModeSettingGlitch(this.file, this.choices);
  final String file;
  final List<T> Function() choices;

  @override
  Future<T> build() async {
    final options = choices();
    try {
      final name = await (await _settingFileGlitch(file)).readAsString();
      return options.firstWhere(
        (m) => m.name == name,
        orElse: () => options.first,
      );
    } on FileSystemException {
      return options.first;
    }
  }

  Future<void> set(T value) => writeGlitch(() async {
    await writeTextFileGlitch(await _settingFileGlitch(file), value.name);
    return value;
  });
}
