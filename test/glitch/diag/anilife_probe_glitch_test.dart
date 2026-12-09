// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/eval/javascript/service.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/glitch/services/http/sni_fragment_glitch.dart';

void main() {
  test('anilife probe', () async {
    final code = Platform.environment['ANILIFE_JS'];
    if (code == null) return;
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    const sni = SniFragmentConfig(enabled: true);
    const dns = SniProxyDns();
    await GlitchSniProxy.apply(sni, dns);
    addTearDown(() => GlitchSniProxy.apply(sni.copyWith(enabled: false), dns));
    print('SNI proxy port ${GlitchSniProxy.port}');
    final service = JsExtensionService(
      Source(
          id: 1468990317,
          name: 'Anilife',
          lang: 'ko',
          baseUrl: 'https://anilife01.tv',
          itemType: ItemType.anime,
        )
        ..sourceCodeLanguage = SourceCodeLanguage.javascript
        ..sourceCode = File(code).readAsStringSync(),
    );
    try {
      final latest = await service.getLatestUpdates(1);
      var episodes = <dynamic>[];
      for (final item in latest.list.where(
        (i) => !(i.link ?? '').startsWith('__'),
      )) {
        print('ITEM ${item.name} ${item.link}');
        final detail = await service.getDetail(item.link!);
        episodes = detail.chapters ?? [];
        print('EPISODES ${episodes.length}');
        if (episodes.isNotEmpty) break;
      }
      final ep = episodes.first;
      print('EP ${ep.name} ${ep.url}');
      final videos = await service.getVideoList(ep.url!);
      for (final v in videos) {
        print(
          'VIDEO quality=${v.quality} url=${v.url} headers=${jsonEncode(v.headers)}',
        );
      }
    } finally {
      service.dispose();
      HttpOverrides.global = overrides;
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
