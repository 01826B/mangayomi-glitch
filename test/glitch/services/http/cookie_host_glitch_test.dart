import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/eval/javascript/service.dart';
import 'package:mangayomi/glitch/services/http/cookie_host_glitch.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/services/http/m_client.dart';

void main() {
  test('stored hosts match exactly or on a domain boundary only', () {
    const stored = 'example.com';
    expect(hostsMatchGlitch('example.com', stored), isTrue);
    expect(hostsMatchGlitch('www.example.com', stored), isTrue);
    expect(hostsMatchGlitch('img.cdn.example.com', stored), isTrue);
    expect(hostsMatchGlitch('example.com', 'www.example.com'), isTrue);
    expect(hostsMatchGlitch('notexample.com', stored), isFalse);
    expect(hostsMatchGlitch('example.com.evil.net', stored), isFalse);
    expect(hostsMatchGlitch('example.co', stored), isFalse);
    expect(hostsMatchGlitch('img.example.com', 'www.example.com'), isFalse);
  });

  test('getCookiesPref and removeCookiesForHost use the same rule', () {
    final stored = [
      MCookie()
        ..host = 'example.com'
        ..cookie = 'cf=1',
    ];
    expect(
      MClient.getCookiesPref('https://www.example.com/', cookiesList: stored),
      {'cookie': 'cf=1'},
    );
    expect(
      MClient.getCookiesPref('https://notexample.com/', cookiesList: stored),
      isEmpty,
    );
    expect(
      MClient.getCookiesPref(
        'https://example.com.evil.net/',
        cookiesList: stored,
      ),
      isEmpty,
    );
    expect(MClient.removeCookiesForHost(stored, 'notexample.com'), stored);
    expect(MClient.removeCookiesForHost(stored, 'www.example.com'), isEmpty);
  });

  group('extension Client', () {
    late Directory dir;
    late HttpServer site;
    HttpOverrides? saved;
    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      saved = HttpOverrides.current;
      HttpOverrides.global = null;
      await Isar.initializeIsarCore(download: true);
      dir = Directory.systemTemp.createTempSync('cookie_host');
      isar = await Isar.open(
        [SourceSchema, SettingsSchema],
        directory: dir.path,
        name: 'cookie_host',
      );
      await settingsRepository.update(
        (s) => s
          ..cookiesList = [
            MCookie()
              ..host = '127.0.0.1'
              ..cookie = 'cf_clearance=stored',
          ]
          ..userAgent = 'stored-ua',
      );
      site = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      site.listen((req) {
        req.response
          ..write(
            jsonEncode({
              'cookie': req.headers.value('cookie'),
              'ua': req.headers.value('user-agent'),
            }),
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

    test('stored cookie and UA go to the stored host only', () async {
      final service = JsExtensionService(
        Source(id: 44, name: 'cookie')
          ..sourceCode =
              '''
        class DefaultExtension extends MProvider {
          async getPopular(page) {
            const c = new Client();
            const same = JSON.parse((await c.get("http://127.0.0.1:${site.port}/", {"User-Agent": "ext-ua"})).body);
            const other = JSON.parse((await c.get("http://localhost:${site.port}/", {"User-Agent": "ext-ua"})).body);
            return {list: [{name: JSON.stringify({same, other})}], hasNextPage: false};
          }
        }
      ''',
      );
      try {
        final popular = await service.getPopular(1);
        expect(jsonDecode(popular.list.single.name!), {
          'same': {'cookie': 'cf_clearance=stored', 'ua': 'stored-ua'},
          'other': {'cookie': null, 'ua': 'ext-ua'},
        });
      } finally {
        service.dispose();
      }
      await Future<void>.delayed(Duration.zero);
    });
  });
}
