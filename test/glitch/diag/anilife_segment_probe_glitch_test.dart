// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/eval/javascript/service.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/services/download_manager/m3u8/m3u8_downloader.dart';
import 'package:mangayomi/services/http/m_client.dart';
import 'package:mangayomi/glitch/services/http/sni_fragment_glitch.dart';

void main() {
  test('anilife segment probe', () async {
    final code = Platform.environment['ANILIFE_JS'];
    final ep = Platform.environment['ANILIFE_EP'];
    if (code == null || ep == null) return;
    HttpOverrides.global = null;
    const sni = SniFragmentConfig(enabled: true);
    const dns = SniProxyDns();
    await GlitchSniProxy.apply(sni, dns);
    addTearDown(() => GlitchSniProxy.apply(sni.copyWith(enabled: false), dns));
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
      final detail = await service.getDetail(ep.split(':').first);
      final chapter = (detail.chapters ?? []).firstWhere(
        (c) => (c.name ?? '').startsWith('${ep.split(':').last}화'),
      );
      print('EP ${chapter.name} ${chapter.url}');
      final videos = await service.getVideoList(chapter.url!);
      for (final v in videos) {
        print(
          'VIDEO quality=${v.quality} url=${v.url} headers=${jsonEncode(v.headers)}',
        );
      }
      final video = videos.first;
      final http = MClient.init(reqcopyWith: {'useDartHttpClient': true});
      final headers = (video.headers ?? {}).cast<String, String>();
      var uri = Uri.parse(video.url);
      var body = (await http.get(uri, headers: headers)).body;
      for (var d = 0; d < 5; d++) {
        final variant = selectM3u8VariantUrl(uri.toString(), body);
        if (variant == null) break;
        print('VARIANT $variant');
        uri = Uri.parse(variant);
        body = (await http.get(uri, headers: headers)).body;
      }
      final lines = body
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty && !l.startsWith('#'))
          .toList();
      print('SEGMENTS ${lines.length}');
      print('HEADER ${body.split('\n').take(6).join(' | ')}');
      for (final n in [1, 215, 216, 217, lines.length]) {
        if (n < 1 || n > lines.length) continue;
        final url = resolveM3u8Reference(uri.toString(), lines[n - 1]);
        final r = await http.get(
          Uri.parse(url),
          headers: {...headers, 'Range': 'bytes=0-0'},
        );
        print(
          'TS_$n status=${r.statusCode} len=${r.headers['content-length'] ?? r.headers['content-range']} url=$url',
        );
      }
      final hosts = lines
          .map((l) => Uri.parse(resolveM3u8Reference(uri.toString(), l)).host)
          .toSet();
      print('HOSTS $hosts');
      final u216 = Uri.parse(resolveM3u8Reference(uri.toString(), lines[215]));
      for (final h in hosts) {
        final r = await http.get(
          u216.replace(host: h),
          headers: {...headers, 'Range': 'bytes=0-0'},
        );
        print(
          'ALT $h status=${r.statusCode} range=${r.headers['content-range']}',
        );
      }
      final again = (await http.get(
        Uri.parse(video.url),
        headers: headers,
      )).body;
      final v2 = selectM3u8VariantUrl(video.url, again)!;
      final b2 = (await http.get(Uri.parse(v2), headers: headers)).body;
      final l2 = b2
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty && !l.startsWith('#'))
          .toList();
      print(
        'SECOND seg216=${resolveM3u8Reference(v2, l2[215])} same=${l2[215] == lines[215]}',
      );
    } finally {
      service.dispose();
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
