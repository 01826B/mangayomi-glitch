import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/services/upscale/model_catalog_glitch.dart';
import 'package:mangayomi/glitch/services/upscale/model_store_glitch.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('published packages preserve current two-times weights without QNN duplication', () {
    final legacy = jsonDecode(
      File('tool/upscale_models_v1_glitch.json').readAsStringSync(),
    ) as Map;
    expect(upscaleModelRevisionGlitch, 1);
    expect(
      upscaleModelCatalogGlitch.keys.where((key) => !key.startsWith('shared-')),
      hasLength(12),
    );
    final android = UpscaleModelStoreGlitch(platform: 'android');
    addTearDown(android.dispose);
    expect(android.spec(1), legacy['desktop-1']);
    for (final entry in upscaleModelCatalogGlitch.entries) {
      if (!legacy.containsKey(entry.key)) continue;
      final files = entry.value['files'] as Map;
      final previous = legacy[entry.key]['files'] as Map;
      expect(files['LICENSE.txt'], previous['LICENSE.txt']);
      for (final file in files.entries) {
        expect(
          file.value,
          previous[file.key],
          reason: '${entry.key}/${file.key}',
        );
        if (entry.key.startsWith('desktop-')) {
          expect(file.key, isNot(startsWith('neural/')));
        }
      }
    }
    expect(
      File('pubspec.yaml').readAsStringSync(),
      isNot(contains('assets/coreml_glitch/')),
    );
    for (final name in ['upscale_glitch', 'upscale_gpu_glitch']) {
      final source = File('rust/src/$name.rs')
          .readAsStringSync()
          .split('#[cfg(test)]')
          .first;
      expect(source, isNot(contains('include_bytes!')));
      expect(source, isNot(contains('include_str!')));
    }
  });

  test(
    'each new model installs from the app bundle and survives a reload',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'bundled-upscale-models',
      );
      addTearDown(() => root.delete(recursive: true));
      final store = UpscaleModelStoreGlitch(
        directory: () async => root,
        platform: 'android',
        baseUrl: 'http://127.0.0.1:1',
      );
      addTearDown(store.dispose);
      final models = {
        9: 'opencomic-fast-v3-x2',
        10: 'artcnn-c4f32-x2',
        11: 'fallin-soft-x2',
      };

      await store.load();
      expect(store.installedModes, isEmpty);
      for (final entry in models.entries) {
        expect(store.isBundled(entry.key), isTrue);
        expect(store.bundleName(entry.key), 'shared-${entry.key}');
        await store.download(entry.key);
        final path = (await store.pathFor(entry.key))!;
        expect(File('$path/${entry.value}.param').existsSync(), isTrue);
        expect(File('$path/${entry.value}.bin').existsSync(), isTrue);
        expect(File('$path/LICENSE.txt').existsSync(), isTrue);
      }

      final reopened = UpscaleModelStoreGlitch(
        directory: () async => root,
        platform: 'android',
      );
      addTearDown(reopened.dispose);
      await reopened.load();
      expect(reopened.installedModes, models.keys.toSet());
      await reopened.remove(10);
      expect(await reopened.pathFor(10), isNull);
      await reopened.download(10);
      expect(await reopened.pathFor(10), isNotNull);
    },
  );

  test('public packages install through the production downloader', () async {
    final root = Directory(Platform.environment['GLITCH_LIVE_MODEL_DIR']!);
    for (final platform in ['desktop', 'android', 'apple']) {
      final store = UpscaleModelStoreGlitch(
        directory: () async => root,
        platform: platform,
      );
      try {
        await store.load();
        for (final mode in [1, 2, 3, 4, 8]) {
          await store.download(mode);
          expect(
            await store.acquire(mode),
            isNotNull,
            reason: '$platform-$mode',
          );
          store.release(mode);
        }
      } finally {
        store.dispose();
      }
    }
  }, skip: !Platform.environment.containsKey('GLITCH_LIVE_MODEL_DIR'));
}
