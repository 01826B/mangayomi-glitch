import 'package:mangayomi/glitch/utils/locale_glitch.dart';
import 'package:shiori/shiori.dart';

import 'dart:convert';
import 'dart:io';

import 'package:mangayomi/glitch/services/atomic_json_glitch.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:path_provider/path_provider.dart';
import 'package:mangayomi/glitch/utils/toast_glitch.dart';

final hideDetailDiscoveryGlitchProvider =
    AsyncNotifierProvider<HideDetailDiscoveryGlitch, bool>(
      HideDetailDiscoveryGlitch.new,
      retry: (_, _) => null,
    );

class HideDetailDiscoveryGlitch extends AsyncNotifier<bool> {
  HideDetailDiscoveryGlitch({this.directory = getApplicationSupportDirectory});

  final Future<Directory> Function() directory;
  final _writes = DbWriteQueue();

  Future<File> _file() async =>
      File('${(await directory()).path}/glitch_detail_visibility.json');

  @override
  Future<bool> build() async {
    final file = await _file();
    if (!await file.exists()) return false;
    final json = jsonDecode(await file.readAsString());
    if (json is! Map || json['hideRecommendationsAndRelated'] is! bool) {
      throw const FormatException('Invalid detail visibility setting');
    }
    return json['hideRecommendationsAndRelated'] as bool;
  }

  Future<void> setHidden(bool hidden) async {
    final result = _writes.run(() async {
      try {
        await future;
      } catch (_) {}
      final file = await _file();
      await writeJsonFileGlitch(file, {
        'hideRecommendationsAndRelated': hidden,
      });
      if (ref.mounted) state = AsyncData(hidden);
    });
    await result;
  }
}

class DetailVisibilityTileGlitch extends ConsumerWidget {
  const DetailVisibilityTileGlitch({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(hideDetailDiscoveryGlitchProvider);
    final ko = context.koGlitch;
    return ShioriSwitchRow(
      title: ko ? '추천·관련 항목 숨기기' : 'Hide recommendations and related titles',
      value: value.value ?? false,
      onChanged: value.isLoading
          ? null
          : (hidden) async {
              try {
                await ref
                    .read(hideDetailDiscoveryGlitchProvider.notifier)
                    .setHidden(hidden);
              } catch (_) {
                if (context.mounted) {
                  toastSaveFailedGlitch(context);
                }
              }
            },
    );
  }
}
