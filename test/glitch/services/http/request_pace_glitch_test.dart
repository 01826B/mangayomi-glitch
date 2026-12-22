import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/services/http/cloudflare_headers_glitch.dart';
import 'package:mangayomi/glitch/services/http/request_pace_glitch.dart';

void main() {
  const second = Duration(seconds: 1);

  test('no more requests start within a period than declared', () {
    final pace = RequestPaceGlitch([(2, second)]);
    final starts = [for (var i = 0; i < 5; i++) pace.reserve(Duration.zero)];
    expect(starts.map((d) => d.inSeconds), [0, 0, 1, 1, 2]);
    expect(pace.reserve(second * 10), Duration.zero);
  });

  test('every rule holds', () {
    final pace = RequestPaceGlitch([(1, second), (3, second * 10)]);
    final starts = [for (var i = 0; i < 4; i++) pace.reserve(Duration.zero)];
    expect(starts.map((d) => d.inSeconds), [0, 1, 2, 10]);
  });

  test('hosts are asked once and share one limiter', () {
    fakeAsync((time) {
      final asked = <String>[];
      final headers = imageHeadersGlitch(
        SourcePaceGlitch.tie({'Referer': 'a'}, Object(), (url) async {
          asked.add(url.host);
          return url.host == 'free' ? [] : [(1, second)];
        }),
        {'X': '1'},
      );
      expect(headers, {'Referer': 'a', 'X': '1'});
      final pace = SourcePaceGlitch.of(headers)!;
      final done = <String>[];
      for (final host in ['free', 'free', 'one', 'one', 'two']) {
        pace.wait(Uri.https(host, '/a')).then((_) => done.add(host));
      }
      time.flushMicrotasks();
      expect(done, ['free', 'free', 'one']);
      time.elapse(second * 3);
      expect(done, ['free', 'free', 'one', 'one', 'two']);
      expect(asked, ['free', 'one', 'two']);
    });
  });

  test('covers left out of a limit do not free the pages', () async {
    final asked = <String>[];
    final pace = SourcePaceGlitch((url) async {
      asked.add(url.path);
      return url.path.startsWith('/covers/')
          ? []
          : [(1, const Duration(milliseconds: 200))];
    });
    await pace.wait(Uri.https('a', '/covers/1.png'));
    await pace.wait(Uri.https('a', '/covers/2.png'));
    final clock = Stopwatch()..start();
    await pace.wait(Uri.https('a', '/media/1/1.png'));
    await pace.wait(Uri.https('a', '/media/1/2.png'));
    expect(clock.elapsedMilliseconds, greaterThanOrEqualTo(190));
    expect(asked, ['/covers/1.png', '/media/1/1.png']);
  });

  test('sources are asked one after another', () async {
    var active = 0, most = 0;
    Future<List<(int, Duration)>> ask(Uri url) async {
      most = max(most, ++active);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      active--;
      return [];
    }

    await Future.wait([
      for (var i = 0; i < 6; i++)
        SourcePaceGlitch(ask).wait(Uri.https('host$i', '/')),
    ]);
    expect(most, 1);
  });

  test('a limit that cannot be read holds nothing back', () {
    fakeAsync((time) {
      final pace = SourcePaceGlitch((_) => throw StateError('unsupported'));
      var done = false;
      pace.wait(Uri.https('a', '/')).then((_) => done = true);
      time.flushMicrotasks();
      expect(done, isTrue);
      expect(SourcePaceGlitch.of({'Referer': 'a'}), isNull);
    });
  });
}
