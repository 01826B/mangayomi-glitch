import 'package:mangayomi/utils/extensions/others.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shiori/shiori.dart';
import 'package:mangayomi/glitch/services/translate/device_ocr_glitch.dart';
import 'package:mangayomi/glitch/services/upscale/model_store_glitch.dart';
import 'package:mangayomi/glitch/services/upscale/upscale_glitch.dart';
import 'package:mangayomi/utils/platform_utils.dart';
import 'package:mangayomi/utils/error_toast.dart';

import 'dart:io';

import 'package:mangayomi/glitch/services/upscale/remote_upscale_glitch.dart';
import 'package:mangayomi/glitch/utils/locale_glitch.dart';

/// Glitch › Upscale › Manga › Model downloads: the models that upscale on
/// this device, the selected one in a group of its own. The text recognition
/// model is on Glitch › Translation ([OcrModelRowGlitch]).
class ModelSettingsScreenGlitch extends ConsumerWidget {
  const ModelSettingsScreenGlitch({super.key});

  static const _downloads = [
    MangaUpscaleModeGlitch.anime4k,
    MangaUpscaleModeGlitch.waifu2x,
    MangaUpscaleModeGlitch.realcugan,
    MangaUpscaleModeGlitch.realesrgan,
    MangaUpscaleModeGlitch.janaiSpan,
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ko = context.koGlitch;
    final models = ref.watch(installedUpscaleModelsProviderGlitch);
    final available = ref.watch(availableMangaUpscaleModesProviderGlitch);
    final global =
        ref.watch(mangaUpscaleProviderGlitch).value ??
        MangaUpscaleModeGlitch.off;
    final remote = ref.watch(remoteUpscaleConfigProviderGlitch).value;
    final selected =
        upscaleProcessorGlitch(global, remote) == UpscaleProcessorGlitch.device
        ? global
        : null;
    final installed = models.value;
    final bundledModes = MangaUpscaleModeGlitch.local
        .where((mode) => mode.nativeMode >= 9 && mode.nativeMode <= 11)
        .toList();
    Widget row(MangaUpscaleModeGlitch mode) => ModelDownloadRowGlitch(
      id: mode.nativeMode,
      label: mode.label(ko),
      description: _modelDescription(mode, ko),
      bundled: mode.nativeMode >= 9 && mode.nativeMode <= 11,
      selectionStatus: mode == selected ? (ko ? '선택됨' : 'Selected') : null,
      note: mode == MangaUpscaleModeGlitch.janaiSpan
          ? (ko
                ? '\n비상업적 사용 (CC BY-NC 4.0)'
                : '\nNon-commercial use (CC BY-NC 4.0)')
          : '',
      npu:
          available.contains(mode) &&
          installed?.contains(mode.nativeMode) != true,
    );
    return Scaffold(
      appBar: AppBar(title: Text(ko ? '업스케일 모델 관리' : 'Manage upscale models')),
      body: ListView(
        padding: pageInsets(context),
        children: [
          if (selected != null && !_downloads.contains(selected))
            ShioriSettingsGroup(
              title: ko ? '현재 선택된 모델' : 'Selected model',
              children: [
                ShioriSettingRow(
                  title: selected.label(ko),
                  subtitle: ko ? '다운로드 불필요' : 'No download needed',
                ),
              ],
            ),
          if (installed == null)
            if (models.hasError)
              ShioriSettingRow(
                title: ko ? '모델 목록을 불러오지 못했습니다' : 'Could not load models',
                subtitle: ko ? '다시 시도' : 'Try again',
                onTap: () =>
                    ref.invalidate(installedUpscaleModelsProviderGlitch),
              )
            else
              const Center(child: CircularProgressIndicator())
          else ...[
            if (bundledModes.isNotEmpty)
              ShioriSettingsGroup(
                title: ko ? '기본 제공 모델' : 'Included models',
                footer: ko ? '설치한 모델은 업스케일 › 만화 › 모델에서 선택할 수 있습니다.' : 'Select an installed model in Upscale › Manga › Model.',
                children: [for (final mode in bundledModes) row(mode)],
              ),
            ShioriSettingsGroup(
              title: ko ? '설치된 모델' : 'Installed models',
              footer: ko
                  ? '사용할 모델은 업스케일 › 만화 › 모델에서 선택합니다.'
                  : 'Choose the model to use in Upscale › Manga › Model.',
              children: [
                for (final mode in _downloads)
                  if (installed.contains(mode.nativeMode)) row(mode),
                if (!_downloads.any(
                  (mode) => installed.contains(mode.nativeMode),
                ))
                  ShioriSettingRow(
                    title: ko ? '설치된 모델 없음' : 'No installed models',
                  ),
              ],
            ),
            if (_downloads.any((mode) => !installed.contains(mode.nativeMode)))
              ShioriSettingsGroup(
                title: ko ? '다운로드 가능한 모델' : 'Available to download',
                children: [
                  for (final mode in _downloads)
                    if (!installed.contains(mode.nativeMode)) row(mode),
                ],
              ),
          ],
        ],
      ),
    );
  }
}

String _modelDescription(MangaUpscaleModeGlitch mode, bool ko) => switch (mode.name) {
  'anime4k' => ko ? '선화와 애니풍 이미지에 적합 · 질감 복원은 제한적' : 'For line art and anime style · limited texture recovery',
  'waifu2x' => ko ? '일러스트 노이즈 감소에 적합 · 사진에는 덜 적합' : 'For denoising illustrations · less suited to photos',
  'realcugan' => ko ? '만화·일러스트 확대용 · 결과는 원본에 따라 다름' : 'For manga and illustration enlargement · results vary by source',
  'realesrgan' => ko ? '다양한 이미지 확대용 · 원본 질감이 달라질 수 있음' : 'For varied image enlargement · source texture may change',
  'janaiSpan' => ko ? '일러스트용 · 비상업적 사용 (CC BY-NC 4.0)' : 'For illustrations · non-commercial use (CC BY-NC 4.0)',
  'openComicFast' => ko ? '만화 페이지용 · 선과 글자 주변을 또렷하게' : 'For manga pages · emphasizes edges and lettering',
  'artCnn' => ko ? '그림·일러스트용 · 세부 묘사를 강조' : 'For artwork and illustrations · emphasizes detail',
  'fallinSoft' => ko ? '부드러운 보정용 · 과한 선명도를 피하고 싶을 때' : 'For softer enhancement · when you want less sharpening',
  _ => '',
};
/// The model that recognizes text on this device, a row of
/// Glitch › Translation. [selected] says text recognition uses it.
class OcrModelRowGlitch extends StatelessWidget {
  const OcrModelRowGlitch({super.key, required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) => ModelDownloadRowGlitch(
    id: deviceOcrModelModeGlitch,
    title: context.koGlitch ? '기기 글자 인식 모델' : 'On-device recognition model',
    label: 'PP-OCRv5 + Hayai OCR Nova',
    license: 'Apache-2.0',
    selectionStatus: selected ? (context.koGlitch ? '사용 중' : 'In use') : null,
  );
}

/// One model on this device: its size and state, and a tap that downloads
/// it, cancels the download or deletes it.
class ModelDownloadRowGlitch extends ConsumerWidget {
  const ModelDownloadRowGlitch({
    super.key,
    required this.id,
    required this.label,
    this.title,
    this.license,
    this.note = '',
    this.selectionStatus,
    this.npu = false,
    this.description = '',
    this.bundled = false,
  });

  final int id;

  /// The model's name: the row's title, or the first line under [title].
  final String label;
  final String? title, license;
  final String note;

  final String? selectionStatus;

  /// Whether the NPU runs this model without the download.
  final bool npu;
  final String description;
  final bool bundled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ko = context.koGlitch;
    final models = ref.watch(installedUpscaleModelsProviderGlitch);
    ref.watch(upscaleModelChangesProviderGlitch);
    final store = UpscaleModelStoreGlitch.instance;
    final installed = models.value?.contains(id) == true;
    final name = title == null
        ? ''
        : '$label${license == null ? '' : ' ($license)'}\n';
    final use = selectionStatus == null ? '' : '$selectionStatus · ';
    return ShioriSettingRow(
      title: title ?? label,
      subtitle:
          '$name$use${store.sizeFor(id, installed: installed).formattedFileSize()} · ${store.progress.containsKey(id)
              ? '${(store.progress[id]! * 100).floor()}%'
              : store.preparing.contains(id)
              ? (ko ? '준비 중' : 'Preparing')
              : installed
              ? (ko ? '다운로드됨' : 'Downloaded')
              : npu
              ? (ko ? 'NPU로 처리해 다운로드할 필요 없음' : 'Runs on the NPU, no download needed')
              : (ko ? '다운로드 필요' : 'Not downloaded')}$note',
      trailing: Tooltip(
        message: store.progress.containsKey(id)
            ? (ko ? '취소' : 'Cancel')
            : installed
            ? (ko ? '삭제' : 'Delete')
            : (ko ? '다운로드' : 'Download'),
        child: Icon(
          store.progress.containsKey(id)
              ? Symbols.close_rounded
              : installed
              ? Symbols.delete_rounded
              : Symbols.download_rounded,
        ),
      ),
      onTap: models.hasError || !models.hasValue || store.preparing.contains(id)
          ? null
          : () async {
              if (store.progress.containsKey(id)) {
                store.cancel(id);
                return;
              }
              try {
                if (store.installedModes.contains(id)) {
                  final confirmed = await showShioriConfirm(
                    context,
                    title: ko ? '모델 삭제' : 'Delete model',
                    message: ko
                        ? '$label 모델 파일을 이 기기에서 삭제합니다. 선택 설정은 유지됩니다.'
                        : 'Delete $label model files from this device. Selections are preserved.',
                    confirmLabel: ko ? '삭제' : 'Delete',
                    destructive: true,
                  );
                  if (confirmed == true) await store.remove(id);
                } else {
                  await store.download(id);
                  if (id == deviceOcrModelModeGlitch && Platform.isAndroid) {
                    await store.prepare(id, deviceOcrWarmUpGlitch);
                  }
                }
              } catch (error, stack) {
                if (context.mounted) {
                  toastError(
                    error,
                    stack: stack,
                    source: 'upscale-models',
                    message: error is StateError
                        ? (ko
                              ? '모델을 사용 중입니다. 처리가 끝난 뒤 다시 시도합니다.'
                              : 'Model is in use. Try again after processing finishes.')
                        : (ko
                              ? '모델 작업을 완료하지 못했습니다. 저장 공간과 연결을 확인한 뒤 다시 시도합니다.'
                              : 'Could not complete the model operation. Check storage and connection, then retry.'),
                  );
                }
              }
            },
    );
  }
}
