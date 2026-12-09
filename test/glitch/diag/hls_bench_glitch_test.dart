// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mangayomi/services/http/hls_proxy.dart';
import 'package:mangayomi/services/http/m_client.dart';
import 'package:mangayomi/glitch/services/http/sni_fragment_glitch.dart';

void main() {
  test('hls bench', () async {
    final url = Platform.environment['HLS_URL'];
    if (url == null) return;
    final headers =
        jsonDecode(Platform.environment['HLS_HEADERS'] ?? '{}')
                .cast<String, String>()
            as Map<String, String>;
    final count = int.parse(Platform.environment['HLS_COUNT'] ?? '10');
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    if (Platform.environment['HLS_SNI'] == '1') {
      const sni = SniFragmentConfig(enabled: true);
      const dns = SniProxyDns();
      await GlitchSniProxy.apply(sni, dns);
      addTearDown(
        () => GlitchSniProxy.apply(sni.copyWith(enabled: false), dns),
      );
    }
    addTearDown(() => HttpOverrides.global = overrides);
    final client = MClient.defaultClient;

    Future<(int, int, List<int>)> timedGet(
      http.Client c,
      Uri uri,
      Map<String, String> h,
    ) async {
      final sw = Stopwatch()..start();
      final req = http.Request('GET', uri)..headers.addAll(h);
      final res = await c.send(req);
      var ttfb = -1;
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in res.stream) {
        if (ttfb < 0) ttfb = sw.elapsedMilliseconds;
        bytes.add(chunk);
      }
      return (ttfb, sw.elapsedMilliseconds, bytes.takeBytes());
    }

    var playlistUri = Uri.parse(url);
    var body = utf8.decode((await timedGet(client, playlistUri, headers)).$3);
    if (body.contains('#EXT-X-STREAM-INF')) {
      final lines = const LineSplitter().convert(body);
      final variants = <(int, String)>[];
      for (var i = 0; i < lines.length - 1; i++) {
        if (lines[i].startsWith('#EXT-X-STREAM-INF')) {
          final bw = RegExp(r'BANDWIDTH=(\d+)').firstMatch(lines[i]);
          variants.add((int.parse(bw?.group(1) ?? '0'), lines[i + 1].trim()));
        }
      }
      variants.sort((a, b) => b.$1.compareTo(a.$1));
      print('VARIANTS ${variants.map((v) => v.$1).toList()}');
      playlistUri = playlistUri.resolve(variants.first.$2);
      body = utf8.decode((await timedGet(client, playlistUri, headers)).$3);
    }
    final durations = <double>[];
    final segs = <Uri>[];
    double? pending;
    for (final line in const LineSplitter().convert(body)) {
      final t = line.trim();
      if (t.startsWith('#EXTINF:')) {
        pending = double.tryParse(t.substring(8).split(',').first);
      } else if (t.isNotEmpty && !t.startsWith('#')) {
        segs.add(playlistUri.resolve(t));
        durations.add(pending ?? 0);
        pending = null;
      }
    }
    print(
      'SEGMENTS ${segs.length} total ${durations.fold(0.0, (a, b) => a + b).toStringAsFixed(0)}s; first durations ${durations.take(5).toList()}',
    );
    final n = segs.length < count ? segs.length : count;

    Future<void> run(
      String label,
      List<Uri> uris,
      http.Client c,
      Map<String, String> h,
    ) async {
      final sw = Stopwatch()..start();
      var bytesTotal = 0;
      var media = 0.0;
      final rows = <String>[];
      for (var i = 0; i < uris.length; i++) {
        final t0 = sw.elapsedMilliseconds;
        final (ttfb, total, bytes) = await timedGet(c, uris[i], h);
        bytesTotal += bytes.length;
        media += durations[i];
        rows.add(
          '$i:ttfb=${ttfb}ms total=${total}ms ${(bytes.length / 1024).toStringAsFixed(0)}KB start@${t0}ms',
        );
      }
      final secs = sw.elapsedMilliseconds / 1000;
      print(
        '== $label: ${secs.toStringAsFixed(2)}s for ${media.toStringAsFixed(1)}s of media (${(bytesTotal / 1024 / 1024).toStringAsFixed(1)} MB, ${(bytesTotal * 8 / 1e6 / secs).toStringAsFixed(1)} Mbit/s, media bitrate ${(bytesTotal * 8 / 1e6 / media).toStringAsFixed(1)} Mbit/s)',
      );
      for (final r in rows) {
        print('   $r');
      }
    }

    await run('direct sequential', segs.take(n).toList(), client, headers);

    final proxyUrl = await HlsProxyService.instance.createUrl(
      playlistUri.toString(),
      headers,
    );
    final loop = http.Client();
    final rewritten = utf8.decode(
      (await timedGet(loop, Uri.parse(proxyUrl), {})).$3,
    );
    final proxied = const LineSplitter()
        .convert(rewritten)
        .map((s) => s.trim())
        .where((s) => s.startsWith('http://'))
        .map(Uri.parse)
        .toList();
    await run('proxy sequential (mpv-like)', proxied.take(n).toList(), loop, {
      'Range': 'bytes=0-',
    });
    loop.close();
  }, timeout: const Timeout(Duration(minutes: 10)));
}
