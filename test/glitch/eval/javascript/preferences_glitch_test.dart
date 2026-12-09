import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/eval/javascript/service.dart';
import 'package:mangayomi/eval/model/source_preference.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';

void main() {
  late Directory dir;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await Isar.initializeIsarCore(download: true);
    dir = Directory.systemTemp.createTempSync('prefs_glitch');
    isar = await Isar.open(
      [SourceSchema, SourcePreferenceSchema, SourcePreferenceStringValueSchema],
      directory: dir.path,
      name: 'prefs_glitch',
    );
  });
  tearDownAll(() async {
    await dbWriteQueue.run(() async {});
    await isar.close(deleteFromDisk: true);
    dir.deleteSync(recursive: true);
  });

  test('SharedPreferences.get of an undeclared key throws an Error', () async {
    final source = Source(id: 43, name: 'prefs')
      ..sourceCodeLanguage = SourceCodeLanguage.javascript
      ..sourceCode = '''
      class DefaultExtension extends MProvider {
        getSourcePreferences() {
          return [{key: "site", editTextPreference: {title: "t", summary: "s", value: "declared", dialogTitle: "t", dialogMessage: "m"}}];
        }
        getPopular(page) {
          const p = new SharedPreferences();
          let undeclared;
          try { p.get("missing_key"); } catch (e) {
            undeclared = {isError: e instanceof Error, message: e.message};
          }
          return {list: [{name: JSON.stringify({declared: p.get("site"), undeclared})}], hasNextPage: false};
        }
      }
    ''';
    await isar.writeTxn(() => isar.sources.put(source));
    final service = JsExtensionService(source);
    try {
      final popular = await service.getPopular(1);
      expect(jsonDecode(popular.list.single.name!), {
        'declared': 'declared',
        'undeclared': {
          'isError': true,
          'message':
              'Bad state: Error when getting source preference: missing_key',
        },
      });
    } finally {
      service.dispose();
    }
    await Future<void>.delayed(Duration.zero);
  });
}
