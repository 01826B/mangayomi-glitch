import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/page.dart';
import 'package:mangayomi/models/video.dart';
import 'package:mangayomi/services/download_manager/download_isolate_pool.dart';
import 'package:mangayomi/services/download_manager/m3u8/m3u8_downloader.dart';
import 'package:mangayomi/services/download_manager/m_downloader.dart';
import 'package:mangayomi/glitch/services/download_manager/video_download_glitch.dart';
import 'package:mangayomi/src/rust/frb_generated.dart';
import 'package:mangayomi/utils/extensions/string_extensions.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  test('a MIME-only probe cancels the unread response body', () async {
    var cancelled = false;
    final stream = StreamController<List<int>>(
      onCancel: () => cancelled = true,
    );
    final client = MockClient.streaming(
      (_, _) async => http.StreamedResponse(
        stream.stream,
        200,
        headers: {'content-type': 'video/mp4'},
      ),
    );
    addTearDown(client.close);
    expect(
      (await selectDownloadVideoGlitch([
        Video('https://cdn.test/play', '720p', 'watch'),
      ], client))?.hls,
      isFalse,
    );
    expect(cancelled, isTrue);
    await stream.close();
  });

  test(
    'signed playlists and resolved media URLs survive legacy filtering',
    () async {
      final client = MockClient(
        (_) async => throw StateError('No probe needed'),
      );
      addTearDown(client.close);
      for (final video in [
        Video(
          'https://cdn.test/master.m3u8?token=1',
          '720p',
          'https://cdn.test/master.m3u8?token=1',
        ),
        Video(
          'https://cdn.test/PLAYLIST.M3U#fragment',
          '720p',
          'https://source.test/watch/1',
        ),
        Video(
          'http://127.0.0.1:54758/video/token',
          '720p',
          'https://cdn.test/master.m3u8?token=1',
        ),
        Video(
          'https://cdn.test/episode.mp4?token=1',
          '720p',
          'https://source.test/watch/1',
        ),
      ]) {
        expect(
          video.originalUrl.endsWith('.m3u8') ||
              video.originalUrl.endsWith('.m3u') ||
              video.originalUrl.isMediaVideo(),
          isFalse,
        );
        final selected = await selectDownloadVideoGlitch([video], client);
        expect(selected?.video, same(video));
        expect(selected?.hls, !video.url.contains('episode.mp4'));
      }
      final mp4 = Video('https://cdn.test/file.mp4', '480p', 'watch');
      final hls = Video('https://cdn.test/file.m3u8', '720p', 'watch');
      expect(
        (await selectDownloadVideoGlitch([hls, mp4], client))?.video,
        same(mp4),
      );
    },
  );

  test('extensionless media is probed with headers and rejects HTML', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final client = IOClient();
    addTearDown(client.close);
    addTearDown(() => server.close(force: true));
    final paths = <String>[];
    server.listen((request) async {
      paths.add(request.uri.path);
      expect(request.headers.value('referer'), 'https://source.test/');
      expect(request.headers.value('range'), 'bytes=0-2047');
      if (request.uri.path == '/redirect') {
        await request.response.redirect(Uri.parse('/mime'));
        return;
      }
      final (type, body) = switch (request.uri.path) {
        '/mime' => ('application/vnd.apple.mpegurl', '#EXTM3U\n'),
        '/body' => (
          'application/octet-stream',
          '#EXTM3U\n#EXTINF:4,\nsegment.ts\n',
        ),
        '/mp4' => ('video/mp4', 'video'),
        _ => ('text/html', '<html>Not a video</html>'),
      };
      request.response.headers.set('content-type', type);
      request.response.write(body);
      await request.response.close();
    });
    Video video(String path) => Video(
      'http://127.0.0.1:${server.port}/$path',
      '720p',
      'watch',
      headers: {'Referer': 'https://source.test/'},
    );
    for (final path in ['mime', 'body', 'redirect']) {
      expect(
        (await selectDownloadVideoGlitch([
          video('html'),
          video(path),
        ], client))?.hls,
        isTrue,
      );
    }
    expect(
      (await selectDownloadVideoGlitch([video('mp4')], client))?.hls,
      isFalse,
    );
    expect(await selectDownloadVideoGlitch([video('html')], client), isNull);
    expect(paths, contains('/redirect'));
  });

  test('native pool saves signed HLS and MP4 to complete files', () async {
    await RustLib.init();
    final directory = await Directory.systemTemp.createTemp('glitch-video-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final client = IOClient();
    addTearDown(() async {
      DownloadIsolatePool.instance.dispose();
      client.close();
      await server.close(force: true);
      await directory.delete(recursive: true);
    });
    final base = 'http://127.0.0.1:${server.port}';
    const expected = [1, 2, 3, 4, 5, 6];
    server.listen((request) async {
      expect(request.headers.value('referer'), 'https://source.test/');
      if (request.uri.path == '/master.m3u8') {
        request.response.write(
          '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=800000\nmedia.m3u8\n',
        );
      } else if (request.uri.path == '/media.m3u8') {
        request.response.write(
          '#EXTM3U\n#EXTINF:4,\n1.ts\n#EXTINF:4,\n2.ts\n#EXT-X-ENDLIST\n',
        );
      } else {
        request.response.add(
          request.uri.path == '/1.ts'
              ? expected.sublist(0, 3)
              : request.uri.path == '/2.ts'
              ? expected.sublist(3)
              : expected,
        );
      }
      await request.response.close();
    });
    final chapter = Chapter(id: 69, mangaId: 1, name: 'Episode 1')
      ..manga.value = Manga(
        id: 1,
        name: 'Test',
        itemType: ItemType.anime,
        source: 'test',
        sourceId: 1,
        lang: 'en',
        link: '/test',
        imageUrl: '',
        description: '',
        author: '',
        artist: '',
        genre: [],
        status: Status.ongoing,
      );
    final hls = (await selectDownloadVideoGlitch([
      Video(
        '$base/master.m3u8?token=secret',
        '720p',
        'watch',
        headers: {'Referer': 'https://source.test/'},
      ),
    ], client))!;
    expect(hls.hls, isTrue);
    var completed = false;
    await M3u8Downloader(
      m3u8Url: hls.video.url,
      downloadDir: directory.path,
      fileName: '${directory.path}/hls.mp4',
      chapter: chapter,
      subtitles: [],
      headers: hls.video.headers,
    ).download((progress) => completed |= progress.isCompleted);
    expect(completed, isTrue);
    expect(await File('${directory.path}/hls.mp4').readAsBytes(), expected);
    final mp4 = (await selectDownloadVideoGlitch([
      Video(
        '$base/episode.mp4?token=secret',
        '720p',
        'watch',
        headers: hls.video.headers,
      ),
    ], client))!;
    expect(mp4.hls, isFalse);
    completed = false;
    await MDownloader(
      chapter: chapter,
      pageUrls: [
        PageUrl(
          mp4.video.url,
          headers: mp4.video.headers,
          fileName: '${directory.path}/direct.mp4',
        ),
      ],
      subtitles: [],
      subDownloadDir: directory.path,
    ).download((progress) => completed |= progress.isCompleted);
    expect(completed, isTrue);
    expect(await File('${directory.path}/direct.mp4').readAsBytes(), expected);
  }, skip: !const bool.fromEnvironment('GLITCH_NATIVE_DOWNLOAD_TEST'));
}
