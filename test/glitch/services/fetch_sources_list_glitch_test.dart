import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/eval/model/source_preference.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/repositories/source_repository.dart';
import 'package:mangayomi/services/fetch_sources_list.dart';
import 'package:mangayomi/services/isolate_service.dart';

void main() {
  late Directory dir;
  late HttpServer site;
  HttpOverrides? saved;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    saved = HttpOverrides.current;
    HttpOverrides.global = null;
    await Isar.initializeIsarCore(download: true);
    dir = Directory.systemTemp.createTempSync('repo_glitch');
    isar = await Isar.open(
      [
        SourceSchema,
        SourcePreferenceSchema,
        SourcePreferenceStringValueSchema,
        SettingsSchema,
      ],
      directory: dir.path,
      name: 'repo_glitch',
    );
    site = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    site.listen((req) {
      req.response
        ..headers.contentType = ContentType.json
        ..write(
          jsonEncode([
            {
              'id': 900000009,
              'name': 'params',
              'lang': 'ko',
              'baseUrl': 'http://127.0.0.1:${site.port}',
              'version': '1.0.0',
              'sourceCodeLanguage': 1,
              'itemType': 0,
              'isManga': true,
              'sourceCodeUrl': 'http://127.0.0.1:${site.port}/params.js',
              'additionalParams': '{"site":"A"}',
            },
          ]),
        )
        ..close();
    });
  });
  tearDownAll(() async {
    await dbWriteQueue.run(() async {});
    await site.close(force: true);
    await isar.close(deleteFromDisk: true);
    dir.deleteSync(recursive: true);
    HttpOverrides.global = saved;
  });

  test('the listed row keeps additionalParams for the first install', () async {
    final repo = Repo(
      name: 'r',
      jsonUrl: 'http://127.0.0.1:${site.port}/index.json',
    );
    final listed = await fetchRepoSources(repo: repo, itemType: ItemType.manga);
    expect(listed.single.additionalParams, '{"site":"A"}');
    await recordRepoSources(listed, repo, ItemType.manga);
    final row = (await sourceRepository.findByIdAsync(900000009))!;
    expect(row.additionalParams, '{"site":"A"}');

    row
      ..sourceCodeLanguage = SourceCodeLanguage.javascript
      ..sourceCode =
          'class DefaultExtension extends MProvider {'
          ' getHeaders(url) { return {"X-Params": this.source.additionalParams}; } }';
    final headers = await glitchHandleWorkerRequest({
      'source': row,
      'serviceType': 'getHeaders',
    });
    expect(headers, {'X-Params': '{"site":"A"}'});
    await Future<void>.delayed(Duration.zero);
  });
}
